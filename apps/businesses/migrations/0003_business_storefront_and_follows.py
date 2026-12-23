import uuid

import django.db.models.deletion
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("businesses", "0002_sync_business_owners"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.AddField("business", "category", models.CharField(blank=True, max_length=60)),
        migrations.AddField("business", "phone", models.CharField(blank=True, max_length=24)),
        migrations.AddField("business", "email", models.EmailField(blank=True, max_length=254)),
        migrations.AddField("business", "website", models.URLField(blank=True, max_length=240)),
        migrations.AddField("business", "location", models.CharField(blank=True, max_length=120)),
        migrations.AddField("business", "logo", models.ImageField(blank=True, upload_to="businesses/logos/")),
        migrations.AddField(
            "business", "cover", models.ImageField(blank=True, upload_to="businesses/covers/")
        ),
        migrations.CreateModel(
            name="BusinessFollow",
            fields=[
                (
                    "id",
                    models.UUIDField(primary_key=True, serialize=False, editable=False, default=uuid.uuid4),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                (
                    "business",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="followers",
                        to="businesses.business",
                    ),
                ),
                (
                    "follower",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="business_follows",
                        to=settings.AUTH_USER_MODEL,
                    ),
                ),
            ],
            options={"abstract": False},
        ),
        migrations.AddConstraint(
            model_name="businessfollow",
            constraint=models.UniqueConstraint(
                fields=("follower", "business"), name="unique_business_follow"
            ),
        ),
    ]
