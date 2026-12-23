import uuid

import django.db.models.deletion
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("marketplace", "0003_listing_business"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]
    operations = [
        migrations.CreateModel(
            name="MarketplaceAppeal",
            fields=[
                (
                    "id",
                    models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False, serialize=False),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("reason", models.TextField(max_length=2000)),
                (
                    "status",
                    models.CharField(
                        max_length=10,
                        default="pending",
                        choices=[("pending", "Pending"), ("approved", "Approved"), ("rejected", "Rejected")],
                    ),
                ),
                ("review_reason", models.TextField(max_length=2000, blank=True)),
                ("reviewed_at", models.DateTimeField(null=True, blank=True)),
                (
                    "seller",
                    models.ForeignKey(
                        to=settings.AUTH_USER_MODEL,
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="marketplace_appeals",
                    ),
                ),
                (
                    "reviewer",
                    models.ForeignKey(
                        to=settings.AUTH_USER_MODEL,
                        on_delete=django.db.models.deletion.SET_NULL,
                        null=True,
                        blank=True,
                        related_name="marketplace_appeal_reviews",
                    ),
                ),
            ],
            options={
                "constraints": [
                    models.UniqueConstraint(
                        fields=("seller",),
                        condition=models.Q(status="pending"),
                        name="one_pending_marketplace_appeal",
                    )
                ]
            },
        )
    ]
