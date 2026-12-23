from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Listing(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    business = models.ForeignKey("businesses.Business", on_delete=models.PROTECT, null=True, blank=True)
    title = models.CharField(max_length=120)
    description = models.TextField(max_length=4000)
    listing_type = models.CharField(
        max_length=10,
        choices=[("product", "Product"), ("service", "Service")],
        default="product",
    )
    category = models.CharField(max_length=60, blank=True)
    price = models.DecimalField(max_digits=14, decimal_places=2)
    currency = models.ForeignKey("country_config.Currency", on_delete=models.PROTECT)
    stock = models.PositiveIntegerField(default=0)
    is_published = models.BooleanField(default=False)
    is_hidden = models.BooleanField(default=False)
    submission_key = models.UUIDField(null=True, editable=False)

    trading_area = models.CharField(max_length=100, blank=True)
    latitude = models.DecimalField(max_digits=4, decimal_places=2, null=True, blank=True)
    longitude = models.DecimalField(max_digits=5, decimal_places=2, null=True, blank=True)

    class Meta:
        constraints = [
            models.CheckConstraint(condition=models.Q(price__gte=0), name="listing_price_nonnegative"),
            models.UniqueConstraint(fields=["owner", "submission_key"], name="unique_listing_submission"),
        ]


class MarketplaceAppeal(BaseModel):
    seller = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="marketplace_appeals"
    )
    reason = models.TextField(max_length=2000)
    status = models.CharField(
        max_length=10,
        default="pending",
        choices=[("pending", "Pending"), ("approved", "Approved"), ("rejected", "Rejected")],
    )
    review_reason = models.TextField(max_length=2000, blank=True)
    reviewed_at = models.DateTimeField(null=True, blank=True)
    reviewer = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name="marketplace_appeal_reviews",
    )

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["seller"], condition=models.Q(status="pending"), name="one_pending_marketplace_appeal"
            )
        ]


class ListingImage(BaseModel):
    listing = models.ForeignKey(Listing, on_delete=models.CASCADE, related_name="images")
    image = models.ImageField(upload_to="marketplace/listings/")
    position = models.PositiveSmallIntegerField(default=0)

    class Meta:
        ordering = ["position", "created_at"]
