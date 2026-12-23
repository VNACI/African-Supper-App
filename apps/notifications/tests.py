from datetime import timedelta
from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.core.management import call_command
from django.test import override_settings
from django.utils import timezone
from rest_framework.test import APITestCase

from apps.authentication.models import Device
from apps.groups.models import Group, GroupMessage, Membership
from apps.messaging.models import Conversation, DeletedForUser, Message
from apps.notifications.models import Notification, PushDelivery, Reminder


class ReminderTests(APITestCase):
    def setUp(self):
        self.a, self.b, self.c = [
            get_user_model().objects.create_user(
                phone_number=f"+2327600020{i}", password="Testing-Password-42!"
            )
            for i in range(3)
        ]
        self.client.force_authenticate(self.a)
        self.chat = Conversation.get_or_create_direct(self.a.id, self.b.id)
        self.msg = Message.objects.create(conversation=self.chat, sender=self.b, body="Private message")

    def test_direct_message_alert_is_private_and_read_count_updates(self):
        inbox = "/api/v1/notifications/"
        response = self.client.get(inbox)
        alert = response.data["results"][0]
        self.assertEqual(alert["kind"], "chat")
        self.assertNotIn(self.msg.body, alert["text"])
        self.assertEqual(self.client.get(inbox + "unread/").data["count"], 1)
        self.client.force_authenticate(self.c)
        self.assertEqual(self.client.post(inbox + f"{alert['id']}/read/").status_code, 404)
        self.client.force_authenticate(self.a)
        self.assertEqual(self.client.post(inbox + f"{alert['id']}/read/").status_code, 200)
        self.assertEqual(self.client.get(inbox + "unread/").data["count"], 0)

    def create(self, kind="message", ident=None):
        return self.client.post(
            "/api/v1/reminders/",
            {
                "title": "Follow up",
                "due_at": (timezone.now() + timedelta(hours=1)).isoformat(),
                "target_type": kind,
                "target_id": str(ident or self.msg.id),
            },
            format="json",
        )

    def test_private_message_link_and_no_body_copy(self):
        response = self.create()
        self.assertEqual(response.status_code, 201)
        self.assertNotIn("Private message", str(response.data))
        self.client.force_authenticate(self.c)
        self.assertEqual(self.create().status_code, 400)
        self.assertEqual(self.client.get(f"/api/v1/reminders/{response.data['id']}/").status_code, 404)

    def test_deleted_message_link_is_unavailable(self):
        r = self.create().data
        DeletedForUser.objects.create(user=self.a, message=self.msg)
        self.assertIsNone(self.client.get(f"/api/v1/reminders/{r['id']}/").data["target"])
        self.assertEqual(self.create().status_code, 400)

    def test_group_access_rechecked_after_leaving(self):
        g = Group.objects.create(owner=self.a, name="Group")
        member = Membership.objects.create(group=g, user=self.a, accepted=True)
        message = GroupMessage.objects.create(group=g, author=self.a, body="Group secret")
        r = self.create("group_message", message.id)
        self.assertEqual(r.status_code, 201)
        member.delete()
        self.assertIsNone(self.client.get(f"/api/v1/reminders/{r.data['id']}/").data["target"])

    def test_completion_prevents_delivery_and_reschedule_reopens(self):
        r = self.create().data
        self.assertEqual(self.client.post(f"/api/v1/reminders/{r['id']}/complete/").status_code, 200)
        Reminder.objects.filter(pk=r["id"]).update(due_at=timezone.now() - timedelta(seconds=1))
        call_command("deliver_reminders", verbosity=0)
        self.assertEqual(Notification.objects.filter(kind="reminder").count(), 0)
        response = self.client.patch(
            f"/api/v1/reminders/{r['id']}/",
            {"due_at": (timezone.now() + timedelta(days=1)).isoformat()},
            format="json",
        )
        self.assertIsNone(response.data["completed_at"])

    @override_settings(REMINDER_PUSH_ENABLED=True)
    def test_delivery_idempotency_and_revocation(self):
        device = Device.objects.create(
            user=self.a, device_id="test", platform="android", push_token="test-token"
        )
        r = Reminder.objects.create(
            user=self.a, title="Private title", due_at=timezone.now() - timedelta(seconds=1)
        )
        call_command("deliver_reminders", verbosity=0)
        call_command("deliver_reminders", verbosity=0)
        self.assertEqual(Notification.objects.filter(kind="reminder").count(), 1)
        self.assertEqual(PushDelivery.objects.count(), 1)
        device.is_revoked = True
        device.save()
        with patch("apps.notifications.management.commands.send_reminder_push.send") as send:
            call_command("send_reminder_push", verbosity=0)
            send.assert_not_called()
        self.assertFalse(PushDelivery.objects.filter(reminder=r).exists())

    @override_settings(REMINDER_PUSH_ENABLED=True)
    def test_failed_push_retries_without_duplicate_inbox(self):
        Device.objects.create(user=self.a, device_id="test", platform="android", push_token="test-token")
        Reminder.objects.create(
            user=self.a, title="Private title", due_at=timezone.now() - timedelta(seconds=1)
        )
        call_command("deliver_reminders", verbosity=0)
        with patch(
            "apps.notifications.management.commands.send_reminder_push.send", side_effect=RuntimeError
        ):
            call_command("send_reminder_push", verbosity=0)
        p = PushDelivery.objects.get()
        self.assertEqual(p.attempts, 1)
        self.assertIsNone(p.sent_at)
        PushDelivery.objects.update(next_attempt_at=timezone.now())
        with patch("apps.notifications.management.commands.send_reminder_push.send") as send:
            call_command("send_reminder_push", verbosity=0)
            send.assert_called_once()
        self.assertIsNotNone(PushDelivery.objects.get().sent_at)
        self.assertEqual(Notification.objects.filter(kind="reminder").count(), 1)

    @override_settings(REMINDER_PUSH_ENABLED=True)
    def test_push_registration_uses_authenticated_session_only(self):
        d = Device.objects.create(user=self.a, device_id="mine", platform="android")
        other = Device.objects.create(user=self.b, device_id="other", platform="android")
        self.client.force_authenticate(self.a, token={"session_id": str(other.id)})
        self.assertEqual(
            self.client.post("/api/v1/reminders/push-device/", {"token": "x" * 30}).status_code, 403
        )
        self.client.force_authenticate(self.a, token={"session_id": str(d.id)})
        self.assertEqual(
            self.client.post("/api/v1/reminders/push-device/", {"token": "x" * 30}).status_code, 200
        )
        d.refresh_from_db()
        self.assertEqual(d.push_token, "x" * 30)
        self.assertEqual(self.client.delete("/api/v1/reminders/push-device/").status_code, 200)
        d.refresh_from_db()
        self.assertEqual(d.push_token, "")

    def test_marketplace_nearby_and_search_preserve_visibility(self):
        from apps.country_config.models import Currency
        from apps.marketplace.models import Listing

        currency = Currency.objects.create(code="SLE", name="Leone", symbol="Le")

        def item(title, lat, published=True):
            return Listing.objects.create(
                owner=self.b,
                title=title,
                description="",
                price=10,
                currency=currency,
                stock=1,
                is_published=published,
                latitude=lat,
                longitude=0,
            )

        near = item("Phone nearby", 1)
        item("Phone far away", 20)
        item("Phone private", 0, False)
        item("Unrelated shoes", 0)
        unknown = item("Phone without coordinates", None)
        response = self.client.get("/api/v1/marketplace/listings/?q=Phone&lat=0&lon=0")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(len(response.data["results"]), 3)
        self.assertEqual(str(response.data["results"][-1]["id"]), str(unknown.id))
        self.assertIsNone(response.data["results"][-1]["distance_km"])
        self.assertEqual(str(response.data["results"][0]["id"]), str(near.id))
        self.assertAlmostEqual(response.data["results"][0]["distance_km"], 111.2, delta=1)
        self.assertEqual(self.client.get("/api/v1/marketplace/listings/?lat=nan&lon=0").status_code, 400)


class NotificationPushTests(APITestCase):
    @override_settings(PUSH_NOTIFICATIONS_ENABLED=True)
    def test_marketplace_push_is_generic_and_delivery_is_recorded(self):
        user = get_user_model().objects.create_user(
            phone_number="+23276000888", password="Testing-Password-42!"
        )
        device = Device.objects.create(
            user=user, device_id="market-test", platform="android", push_token="fake-token"
        )
        notification = Notification.objects.create(
            user=user,
            kind="business_listing",
            text="A private store has posted a sensitive item",
        )
        with (
            patch("firebase_admin.get_app", side_effect=ValueError),
            patch("firebase_admin.initialize_app", return_value=object()),
            patch(
                "apps.notifications.management.commands.send_notification_push.send_notification"
            ) as send,
        ):
            call_command("send_notification_push", verbosity=0)
        send.assert_called_once()
        self.assertEqual(send.call_args.args[0].push_token, device.push_token)
        notification.refresh_from_db()
        self.assertIsNotNone(notification.push_sent_at)
        self.assertEqual(notification.push_attempts, 1)

    @override_settings(PUSH_NOTIFICATIONS_ENABLED=False)
    def test_notification_push_is_disabled_by_default(self):
        user = get_user_model().objects.create_user(
            phone_number="+23276000889", password="Testing-Password-42!"
        )
        Notification.objects.create(user=user, kind="business_listing", text="New listing")
        with patch(
            "apps.notifications.management.commands.send_notification_push.send_notification"
        ) as send:
            call_command("send_notification_push", verbosity=0)
        send.assert_not_called()
