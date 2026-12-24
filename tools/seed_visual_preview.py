"""Disposable CI-only data for screenshots of the real Flutter/Django integration."""

import os
from datetime import timedelta
from decimal import Decimal
from io import BytesIO

from django.conf import settings
from django.contrib.auth import get_user_model
from django.core.files.base import ContentFile
from django.utils import timezone
from PIL import Image, ImageDraw

from apps.contacts.models import Contact
from apps.country_config.models import Country, Currency
from apps.groups.models import Group, GroupMessage, Membership
from apps.marketplace.models import Listing, ListingImage
from apps.messaging.models import Conversation, Message, MessageStatus
from apps.notifications.models import Notification, Reminder
from apps.social.models import Comment, Like, Post
from apps.stories.models import Story

if (
    not settings.DEBUG
    or os.environ.get("DJANGO_SETTINGS_MODULE") != "config.settings.test"
    or os.environ.get("CI") != "true"
):
    raise RuntimeError("Preview fixtures may only run in disposable CI with test settings.")


def preview_avatar(index):
    backgrounds = [(225, 239, 230), (250, 231, 216), (246, 235, 205)]
    shirts = [(30, 122, 95), (224, 101, 45), (184, 79, 31)]
    image = Image.new("RGB", (128, 128), backgrounds[index % len(backgrounds)])
    draw = ImageDraw.Draw(image)
    draw.ellipse((42, 14, 86, 62), fill=(112, 75, 54))
    draw.rounded_rectangle((17, 66, 111, 148), radius=34, fill=shirts[index % len(shirts)])
    output = BytesIO()
    image.save(output, format="PNG")
    return ContentFile(output.getvalue(), name=f"preview-avatar-{index}.png")


def preview_listing_image(index):
    backgrounds = [(246, 229, 205), (229, 238, 226), (245, 234, 208)]
    accents = [(153, 91, 44), (224, 101, 45), (30, 122, 95)]
    image = Image.new("RGB", (640, 480), backgrounds[index % len(backgrounds)])
    draw = ImageDraw.Draw(image)
    accent = accents[index % len(accents)]
    if index == 0:
        draw.arc((170, 55, 470, 310), 180, 360, fill=(91, 58, 36), width=22)
        draw.rounded_rectangle((145, 180, 495, 405), radius=38, fill=accent)
        for x in range(180, 480, 48):
            draw.line((x, 195, x - 24, 390), fill=(226, 179, 118), width=8)
    elif index == 1:
        draw.rounded_rectangle((170, 155, 470, 420), radius=32, fill=accent)
        draw.arc((225, 55, 415, 245), 180, 360, fill=(91, 58, 36), width=18)
        draw.line((225, 170, 225, 80), fill=(91, 58, 36), width=14)
        draw.line((415, 170, 415, 80), fill=(91, 58, 36), width=14)
    else:
        for x, y, radius, color in [
            (220, 250, 90, (232, 83, 55)),
            (360, 205, 85, (95, 148, 75)),
            (430, 310, 75, (235, 180, 55)),
        ]:
            draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=color)
    output = BytesIO()
    image.save(output, format="PNG")
    return ContentFile(output.getvalue(), name=f"preview-listing-{index}.png")


User = get_user_model()
currency = Currency.objects.create(code="SLE", name="Leone", symbol="Le")
country = Country.objects.create(
    iso_code="SL", name="Sierra Leone", phone_code="+232", default_currency=currency, is_active=True
)
people = []
for index, (name, handle, bio) in enumerate(
    [
        ("Demo Member", "demo_member", "Building connections, one conversation at a time."),
        ("Aminata · Demo", "aminata_demo", "Handmade pieces and community stories."),
        ("Mohamed · Demo", "mohamed_demo", "Learning, creating and growing together."),
    ]
):
    user = User.objects.create_user(
        phone_number=f"+99900000000{index + 1}",
        email=f"preview{index+1}@example.test",
        password="Preview-Only-2026!",
        phone_verified=True,
        country=country,
    )
    profile = user.profile
    profile.display_name, profile.username, profile.bio = name, handle, bio
    profile.profile_visibility = "contacts"
    profile.save()
    profile.avatar.save(f"preview-avatar-{index}.png", preview_avatar(index), save=True)
    people.append(user)
a, b, c = people
for other in [b, c]:
    Contact.objects.create(owner=a, contact_user=other)
    Contact.objects.create(owner=other, contact_user=a)
    conv = Conversation.get_or_create_direct(a.id, other.id)
    texts = (
        [
            "Hello! Are you joining the community meetup?",
            "Yes, I’ll be there. What time should we meet?",
            "Saturday at 10. We can share our ideas over lunch.",
        ]
        if other == b
        else ["The study group notes are ready.", "Thank you! I will read them this evening."]
    )
    for i, body in enumerate(texts):
        sender = other if i % 2 == 0 else a
        msg = Message.objects.create(conversation=conv, sender=sender, body=body, message_type="text")
        MessageStatus.objects.create(message=msg, recipient=a if sender == other else other)
    conv.last_message_at = timezone.now()
    conv.save()
p = Post.objects.create(
    author=b,
    body="Small businesses, big ideas. What are you creating this week? Let’s support one another.",
    audience="contacts",
)
Like.objects.create(post=p, user=a)
Comment.objects.create(post=p, author=c, body="I’m working on a study group for young developers.")
Post.objects.create(
    author=a, body="A place to connect, share and grow together. Welcome to our community!", audience="public"
)
Story.objects.create(
    owner=b,
    body="A little creativity goes a long way. Make something today.",
    audience="contacts",
    expires_at=timezone.now() + timedelta(hours=20),
)
for index, (title, description, price, stock) in enumerate(
    [
        (
            "Handwoven market basket",
            "A sturdy handwoven basket for everyday shopping. Made with care by a local craft maker.",
            "180.00",
            8,
        ),
        (
            "African print tote bag",
            "A colourful reusable tote with a comfortable shoulder strap.",
            "120.00",
            12,
        ),
        (
            "Fresh vegetable box",
            "A seasonal selection of fresh vegetables. Contact the seller to agree collection.",
            "95.00",
            6,
        ),
    ]
):
    listing = Listing.objects.create(
        owner=b,
        title=title,
        description=description,
        price=Decimal(price),
        currency=currency,
        stock=stock,
        is_published=True,
    )
    ListingImage.objects.create(
        listing=listing,
        image=preview_listing_image(index),
        position=0,
    )
g = Group.objects.create(owner=a, name="Community Creators")
for member in people:
    Membership.objects.create(group=g, user=member, accepted=True)
GroupMessage.objects.create(group=g, author=b, body="Welcome everyone! Share what you are working on.")
g2 = Group.objects.create(owner=c, name="Saturday Study Circle")
Membership.objects.create(group=g2, user=c, accepted=True)
Membership.objects.create(group=g2, user=a, accepted=False)
Reminder.objects.create(user=a, title="Community meetup", due_at=timezone.now() + timedelta(days=2))
Reminder.objects.create(user=a, title="Review study group notes", due_at=timezone.now() + timedelta(hours=4))
Notification.objects.create(
    user=a, kind="reminder", text="Your study session is coming up. Make time for your goals."
)
print("Disposable sample data ready; no real user records or payment balances used.")
