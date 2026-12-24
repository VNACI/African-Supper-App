import uuid
from io import BytesIO

from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from PIL import Image
from rest_framework.test import APITestCase

from apps.businesses.models import Business, BusinessFollow
from apps.country_config.models import Currency
from apps.marketplace.models import Listing, ListingImage
from apps.marketplace.reputation import reputation
from apps.notifications.models import Notification
from apps.orders.models import Order


class MarketplaceReputationTests(APITestCase):
    def setUp(self):
        user = get_user_model()
        self.seller = user.objects.create_user(email="seller@example.invalid")
        self.buyers = [user.objects.create_user(email=f"buyer{i}@example.invalid") for i in range(3)]
        self.currency = Currency.objects.create(code="SLE", name="Leone")
        self.client.force_authenticate(self.seller)
        response = self.client.post("/api/v1/businesses/", {"name": "Test shop", "is_published": True})
        self.assertEqual(response.status_code, 201)
        self.shop = Business.objects.get(pk=response.data["id"])
        self.payload = {
            "business": self.shop.id,
            "title": "Rice",
            "description": "Rice",
            "price": "10.00",
            "stock": 10,
            "currency": self.currency.id,
            "is_published": True,
        }
        posted = self.client.post("/api/v1/marketplace/listings/", self.payload)
        self.assertEqual(posted.status_code, 201, posted.data)
        self.listing = Listing.objects.get(pk=posted.data["id"])

    def order(self, buyer, status="completed"):
        return Order.objects.create(
            listing=self.listing,
            buyer=buyer,
            seller=self.seller,
            currency=self.currency,
            quantity=1,
            total=10,
            status=status,
            idempotency_key=uuid.uuid4(),
        )

    def rate(self, buyer, order, stars):
        self.client.force_authenticate(buyer)
        return self.client.post(f"/api/v1/orders/{order.id}/rate/", {"stars": stars})

    def test_retrying_a_listing_submission_creates_one_listing_per_seller(self):
        route = "/api/v1/marketplace/listings/"
        key = uuid.uuid4()
        payload = {**self.payload, "submission_key": key}
        first = self.client.post(route, payload)
        replay = self.client.post(route, payload)
        self.assertEqual((first.status_code, replay.status_code), (201, 200))
        self.assertEqual(first.data["id"], replay.data["id"])
        self.assertEqual(Listing.objects.filter(owner=self.seller, submission_key=key).count(), 1)
        self.client.force_authenticate(self.buyers[0])
        self.assertEqual(self.client.post(route, payload).status_code, 400)
        self.assertFalse(Listing.objects.filter(owner=self.buyers[0], submission_key=key).exists())

    def test_appeal_is_private_and_only_staff_can_restore_posting(self):
        from rest_framework.exceptions import PermissionDenied, ValidationError

        from apps.marketplace.appeals import review_appeal
        from apps.marketplace.models import MarketplaceAppeal

        for buyer in self.buyers:
            self.rate(buyer, self.order(buyer), 1)
        self.client.force_authenticate(self.seller)
        url = "/api/v1/marketplace/listings/appeals/"
        response = self.client.post(url, {"reason": "Please review these orders and my corrections."})
        self.assertEqual(response.status_code, 201, response.data)
        appeal = MarketplaceAppeal.objects.get(seller=self.seller)
        self.assertEqual(
            self.client.post(url, {"reason": "Another review request with details."}).status_code, 400
        )
        self.client.force_authenticate(self.buyers[0])
        self.assertEqual(self.client.get(url).data, [])
        with self.assertRaises(PermissionDenied):
            review_appeal(appeal.pk, self.seller, "approved", "Approve my own appeal")
        staff = get_user_model().objects.create_superuser(
            phone_number="+23276000999", email="reviewer@example.invalid", password="Test-review-strong-887!"
        )
        review_appeal(appeal.pk, staff, "approved", "Reviewed orders and corrective action.")
        self.assertFalse(reputation(self.seller.pk)["restricted"])
        self.assertEqual(reputation(self.seller.pk)["average"], 1)
        self.listing.refresh_from_db()
        self.assertFalse(self.listing.is_published)
        self.client.force_authenticate(self.seller)
        self.assertEqual(self.client.post("/api/v1/marketplace/listings/", self.payload).status_code, 201)
        with self.assertRaises(ValidationError):
            review_appeal(appeal.pk, staff, "rejected", "Cannot overwrite the decision")
        for buyer in self.buyers:
            self.rate(buyer, self.order(buyer), 1)
        self.assertTrue(reputation(self.seller.pk)["restricted"])

    def test_rejected_appeal_retains_restriction_and_reason(self):
        from apps.marketplace.appeals import review_appeal
        from apps.marketplace.models import MarketplaceAppeal

        for buyer in self.buyers:
            self.rate(buyer, self.order(buyer), 1)
        self.client.force_authenticate(self.seller)
        url = "/api/v1/marketplace/listings/appeals/"
        self.client.post(url, {"reason": "Please investigate the reasons for the restriction."})
        appeal = MarketplaceAppeal.objects.get(seller=self.seller)
        staff = get_user_model().objects.create_superuser(
            phone_number="+23276000999", email="reviewer@example.invalid", password="Test-review-strong-887!"
        )
        review_appeal(appeal.pk, staff, "rejected", "Outstanding buyer issues remain unresolved.")
        self.assertTrue(reputation(self.seller.pk)["restricted"])
        self.assertEqual(
            self.client.get(url).data[0]["review_reason"], "Outstanding buyer issues remain unresolved."
        )

    def test_repeat_buyer_cannot_trigger_takedown_and_low_ratings_cover_all_poster_listings(self):
        individual = Listing.objects.create(
            owner=self.seller,
            currency=self.currency,
            title="Personal",
            description="Used",
            stock=1,
            price=1,
            is_published=True,
        )
        for buyer in [self.buyers[0], self.buyers[0], self.buyers[1]]:
            order = self.order(buyer)
            self.assertEqual(self.rate(buyer, order, 2).status_code, 201)
            self.assertEqual(self.rate(buyer, order, 2).status_code, 200)
        self.assertEqual(reputation(self.seller.id)["buyers"], 2)
        self.listing.refresh_from_db()
        self.assertTrue(self.listing.is_published)
        self.assertEqual(self.rate(self.buyers[2], self.order(self.buyers[2]), 2).status_code, 201)
        self.assertTrue(reputation(self.seller.id)["restricted"])
        self.assertFalse(Listing.objects.filter(owner=self.seller, is_published=True).exists())
        for item in [individual, self.listing]:
            self.assertEqual(self.client.get(f"/api/v1/marketplace/listings/{item.id}/").status_code, 404)
        self.client.force_authenticate(self.seller)
        self.assertEqual(self.client.post("/api/v1/marketplace/listings/", self.payload).status_code, 403)
        self.assertEqual(
            self.client.patch(
                f"/api/v1/marketplace/listings/{individual.id}/", {"is_published": True}
            ).status_code,
            403,
        )
        self.assertTrue(Notification.objects.filter(user=self.seller, text__contains="taken down").exists())

    def test_foreign_business_and_invalid_reviews(self):
        self.client.force_authenticate(self.buyers[0])
        self.assertEqual(self.client.post("/api/v1/marketplace/listings/", self.payload).status_code, 400)
        pending = self.order(self.buyers[0], "pending")
        self.assertEqual(self.rate(self.buyers[0], pending, 1).status_code, 403)
        order = self.order(self.buyers[0])
        self.assertEqual(self.rate(self.seller, order, 1).status_code, 403)
        self.assertEqual(self.rate(self.buyers[0], order, 0).status_code, 400)
        self.assertEqual(self.rate(self.buyers[0], order, 5).status_code, 201)
        self.assertEqual(self.rate(self.buyers[0], order, 1).status_code, 400)
        self.assertEqual(reputation(self.seller.id, self.shop.id)["average"], 5)
        self.assertEqual(self.client.get("/api/v1/notifications/unread/").data["count"], 0)
        self.client.force_authenticate(self.seller)
        self.assertEqual(self.client.get("/api/v1/notifications/unread/").data["count"], 1)
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.is_business_account)

    def test_low_business_score_is_enforced_even_when_overall_score_is_high(self):
        personal = Listing.objects.create(
            owner=self.seller,
            currency=self.currency,
            title="Personal",
            description="Used",
            stock=1,
            price=1,
            is_published=True,
        )
        for buyer in self.buyers:
            strong = self.order(buyer)
            strong.listing = personal
            strong.save(update_fields=["listing"])
            self.assertEqual(self.rate(buyer, strong, 5).status_code, 201)
            self.assertEqual(self.rate(buyer, self.order(buyer), 1).status_code, 201)
        self.assertFalse(reputation(self.seller.id)["restricted"])
        self.assertTrue(reputation(self.seller.id, self.shop.id)["restricted"])
        personal.refresh_from_db()
        self.listing.refresh_from_db()
        self.assertTrue(personal.is_published)
        self.assertFalse(self.listing.is_published)
        self.client.force_authenticate(self.seller)
        self.assertEqual(self.client.post("/api/v1/marketplace/listings/", self.payload).status_code, 403)


class MarketplaceStorefrontTests(APITestCase):
    def setUp(self):
        user = get_user_model()
        self.seller = user.objects.create_user(email="store-owner@example.invalid")
        self.buyer = user.objects.create_user(email="store-follower@example.invalid")
        self.currency = Currency.objects.create(code="SLE", name="Leone")
        self.client.force_authenticate(self.seller)
        response = self.client.post(
            "/api/v1/businesses/",
            {
                "name": "Freetown Foods",
                "description": "Fresh local produce",
                "category": "Food",
                "location": "Freetown",
                "is_published": True,
            },
        )
        self.assertEqual(response.status_code, 201, response.data)
        self.business_id = response.data["id"]

    @staticmethod
    def photo(name="store.jpg"):
        image = Image.new("RGB", (32, 32), color=(224, 101, 45))
        stream = BytesIO()
        image.save(stream, format="JPEG")
        return SimpleUploadedFile(name, stream.getvalue(), content_type="image/jpeg")

    def test_following_a_store_notifies_followers_of_new_listings(self):
        self.client.force_authenticate(self.buyer)
        followed = self.client.post(f"/api/v1/businesses/{self.business_id}/follow/")
        self.assertEqual(followed.status_code, 200, followed.data)
        self.assertTrue(followed.data["following"])
        self.assertEqual(BusinessFollow.objects.filter(business_id=self.business_id).count(), 1)

        self.client.force_authenticate(self.seller)
        response = self.client.post(
            "/api/v1/marketplace/listings/",
            {
                "business": self.business_id,
                "title": "Fresh cassava",
                "description": "Locally harvested",
                "price": "25.00",
                "currency": self.currency.id,
                "stock": 5,
                "is_published": True,
            },
        )
        self.assertEqual(response.status_code, 201, response.data)
        notification = Notification.objects.get(user=self.buyer, kind="business_listing")
        self.assertEqual(notification.target_type, "listing")
        self.assertEqual(str(notification.target_id), response.data["id"])

        self.client.force_authenticate(self.buyer)
        unfollowed = self.client.delete(f"/api/v1/businesses/{self.business_id}/follow/")
        self.assertEqual(unfollowed.status_code, 200)
        self.assertFalse(BusinessFollow.objects.filter(business_id=self.business_id).exists())

    def test_storefront_and_listing_images_are_owner_controlled(self):
        business_media = self.client.post(
            f"/api/v1/businesses/{self.business_id}/media/",
            {"kind": "logo", "file": self.photo()},
            format="multipart",
        )
        self.assertEqual(business_media.status_code, 200, business_media.data)
        self.assertEqual(business_media.data["logo_path"], f"businesses/{self.business_id}/media/logo/")
        self.assertEqual(
            self.client.get(f"/api/v1/businesses/{self.business_id}/media/logo/").status_code,
            200,
        )

        listing = self.client.post(
            "/api/v1/marketplace/listings/",
            {
                "business": self.business_id,
                "title": "Palm oil",
                "description": "Fresh palm oil",
                "price": "45.00",
                "currency": self.currency.id,
                "stock": 3,
                "is_published": True,
            },
        )
        self.assertEqual(listing.status_code, 201, listing.data)
        image = self.client.post(
            f"/api/v1/marketplace/listings/{listing.data['id']}/images/",
            {"image": self.photo("palm-oil.jpg")},
            format="multipart",
        )
        self.assertEqual(image.status_code, 201, image.data)
        self.assertEqual(ListingImage.objects.filter(listing_id=listing.data["id"]).count(), 1)

        self.client.force_authenticate(self.buyer)
        self.assertEqual(
            self.client.get(
                f"/api/v1/marketplace/listings/{listing.data['id']}/images/{image.data['id']}/"
            ).status_code,
            200,
        )
        denied = self.client.post(
            f"/api/v1/marketplace/listings/{listing.data['id']}/images/",
            {"image": self.photo("other.jpg")},
            format="multipart",
        )
        self.assertEqual(denied.status_code, 403)

    def test_followers_are_notified_when_a_draft_is_first_published(self):
        self.client.force_authenticate(self.buyer)
        self.client.post(f"/api/v1/businesses/{self.business_id}/follow/")
        self.client.force_authenticate(self.seller)
        listing = self.client.post(
            "/api/v1/marketplace/listings/",
            {
                "business": self.business_id,
                "title": "Fresh ginger",
                "description": "Local ginger",
                "price": "12.00",
                "currency": self.currency.id,
                "stock": 8,
                "is_published": False,
            },
        )
        self.assertEqual(listing.status_code, 201, listing.data)
        self.assertFalse(Notification.objects.filter(user=self.buyer, kind="business_listing").exists())
        published = self.client.patch(
            f"/api/v1/marketplace/listings/{listing.data['id']}/",
            {"is_published": True},
        )
        self.assertEqual(published.status_code, 200, published.data)
        self.assertEqual(Notification.objects.filter(user=self.buyer, kind="business_listing").count(), 1)

    def test_vendor_can_publish_a_service_listing(self):
        response = self.client.post(
            "/api/v1/marketplace/listings/",
            {
                "business": self.business_id,
                "title": "Home electrical repairs",
                "description": "Residential electrical repair service",
                "listing_type": "service",
                "category": "Home Services",
                "price": "150.00",
                "currency": self.currency.id,
                "stock": 4,
                "is_published": True,
            },
        )
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data["listing_type"], "service")
        self.assertEqual(response.data["category"], "Home Services")


    def test_listing_image_limit_and_edit_preserve_existing_media(self):
        listing = self.client.post(
            "/api/v1/marketplace/listings/",
            {
                "business": self.business_id,
                "title": "Palm oil",
                "description": "Fresh palm oil",
                "price": "45.00",
                "currency": self.currency.id,
                "stock": 8,
                "is_published": True,
            },
        )
        self.assertEqual(listing.status_code, 201, listing.data)
        listing_id = listing.data["id"]
        image_url = f"/api/v1/marketplace/listings/{listing_id}/images/"

        for index in range(8):
            uploaded = self.client.post(
                image_url,
                {"image": self.photo(f"palm-oil-{index}.jpg")},
                format="multipart",
            )
            self.assertEqual(uploaded.status_code, 201, uploaded.data)

        self.assertEqual(ListingImage.objects.filter(listing_id=listing_id).count(), 8)
        updated = self.client.patch(
            f"/api/v1/marketplace/listings/{listing_id}/",
            {"title": "Fresh palm oil"},
        )
        self.assertEqual(updated.status_code, 200, updated.data)
        self.assertEqual(len(updated.data["images"]), 8)
        self.assertEqual(ListingImage.objects.filter(listing_id=listing_id).count(), 8)

        rejected = self.client.post(
            image_url,
            {"image": self.photo("ninth-photo.jpg")},
            format="multipart",
        )
        self.assertEqual(rejected.status_code, 400)
        self.assertEqual(ListingImage.objects.filter(listing_id=listing_id).count(), 8)
