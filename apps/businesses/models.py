from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Business(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    name = models.CharField(max_length=100)
    description = models.TextField(max_length=2000, blank=True)
    category = models.CharField(max_length=60, blank=True)
    phone = models.CharField(max_length=24, blank=True)
    email = models.EmailField(blank=True)
    website = models.URLField(max_length=240, blank=True)
    location = models.CharField(max_length=120, blank=True)
    logo = models.ImageField(upload_to="businesses/logos/", blank=True)
    cover = models.ImageField(upload_to="businesses/covers/", blank=True)
    is_published = models.BooleanField(default=False)
    is_verified = models.BooleanField(default=False)


class BusinessFollow(BaseModel):
    follower = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="business_follows")
    business = models.ForeignKey(Business, on_delete=models.CASCADE, related_name="followers")

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["follower", "business"], name="unique_business_follow"),
            models.CheckConstraint(condition=~models.Q(follower=models.F("business__owner")), name="no_business_owner_follow"),
        ]
