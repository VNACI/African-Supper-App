from django.core.exceptions import PermissionDenied
from django.db import transaction
from django.shortcuts import get_object_or_404, render
from django.views.decorators.cache import never_cache
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.core.access import blocked_ids
from apps.profiles.models import Profile
from apps.social.models import Follow
from apps.social.visibility import visible_posts


class FollowView(APIView):
    def author(self, request, user_id):
        return get_object_or_404(
            type(request.user)
            .objects.select_related("profile")
            .filter(is_active=True)
            .exclude(pk__in=blocked_ids(request.user) | {request.user.pk}),
            pk=user_id,
        )

    def can_follow(self, user, profile):
        # Following is a creator relationship, not permission to view a private
        # profile. Content visibility remains enforced independently by
        # visible_posts; blocks are already excluded by author().
        return profile.allow_followers

    def get(self, request, user_id):
        author = self.author(request, user_id)
        following = Follow.objects.filter(follower=request.user, author=author).exists()
        return Response({"following": following, "can_follow": self.can_follow(request.user, author.profile)})

    @transaction.atomic
    def post(self, request, user_id):
        author = self.author(request, user_id)
        profile = get_object_or_404(Profile.objects.select_for_update(), user=author)
        if not self.can_follow(request.user, profile):
            raise PermissionDenied("This creator is not accepting new followers.")
        Follow.objects.get_or_create(follower=request.user, author=author)
        return Response({"following": True})

    def delete(self, request, user_id):
        Follow.objects.filter(follower=request.user, author_id=user_id).delete()
        return Response({"following": False})


@never_cache
def shared_post(request, post_id):
    """Use a generic landing for guests and enforce the same audience for signed-in browsers."""
    post = None
    if request.user.is_authenticated and request.user.is_active:
        post = visible_posts(request.user).filter(pk=post_id).select_related("author__profile").first()
    response = render(request, "social/shared_post.html", {"post_id": post_id, "post": post})
    response["X-Robots-Tag"] = "noindex, nofollow"
    response["Referrer-Policy"] = "no-referrer"
    return response
