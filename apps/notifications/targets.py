"""Resolve private reminder links against current access; never copy message bodies."""

from django.db.models import Q

from apps.core.access import blocked_ids
from apps.groups.models import Group, GroupMessage, Membership
from apps.marketplace.models import Listing
from apps.messaging.history import visible_messages
from apps.messaging.models import Conversation, ConversationClear, Message


def resolve_target(user, kind, ident):
    if not kind or not ident:
        return None
    destination = {}
    blocked = blocked_ids(user)
    if kind in ("chat", "message"):
        chats = Conversation.objects.filter(Q(user_a=user) | Q(user_b=user)).exclude(
            Q(user_a_id__in=blocked) | Q(user_b_id__in=blocked)
        )
        if kind == "message":
            message = visible_messages(
                Message.objects.filter(pk=ident, conversation__in=chats, is_deleted=False), user.id
            ).first()
            if not message:
                return None
            destination["message_id"] = str(message.pk)
            ident = message.conversation_id
        chat = chats.filter(pk=ident).first()
        if chat and (
            not ConversationClear.objects.filter(conversation=chat, user=user).exists()
            or visible_messages(chat.messages.all(), user.id).exists()
        ):
            return {"type": "chat", "id": str(chat.id), "title": "Conversation", **destination}
    elif kind in ("group", "group_message"):
        from apps.profiles.family import family_allows

        if not family_allows(user.id, "groups_allowed"):
            return None
        groups = Group.objects.filter(
            pk__in=Membership.objects.filter(user=user, accepted=True).values("group_id")
        )
        if kind == "group_message":
            message = (
                GroupMessage.objects.filter(pk=ident, group__in=groups).exclude(author_id__in=blocked).first()
            )
            if not message:
                return None
            destination["message_id"] = str(message.pk)
            ident = message.group_id
        group = groups.filter(pk=ident).first()
        if group:
            return {"type": "group", "id": str(group.id), "title": group.name, **destination}
    elif kind == "listing":
        listing = (
            Listing.objects.filter(pk=ident, is_hidden=False)
            .filter(Q(owner=user) | Q(is_published=True))
            .exclude(owner_id__in=blocked)
            .first()
        )
        if listing:
            return {"type": "listing", "id": str(listing.id), "title": listing.title}
    return None


def notification_target(user, kind, ident):
    if not kind or not ident:
        return None
    if kind == "group_invitation":
        from apps.profiles.family import family_allows

        if not family_allows(user.id, "groups_allowed"):
            return None
        membership = (
            Membership.objects.filter(
                group_id=ident,
                user=user,
                accepted=False,
                group__owner__is_active=True,
            )
            .exclude(group__owner_id__in=blocked_ids(user))
            .select_related("group")
            .first()
        )
        if membership:
            return {
                "type": "group_invitation",
                "id": str(membership.group_id),
                "title": membership.group.name,
            }
    if kind in {"message", "group_message", "chat", "group", "listing"}:
        return resolve_target(user, kind, ident)
    if kind == "post":
        from apps.social.visibility import visible_posts

        if visible_posts(user).filter(pk=ident).exists():
            return {"type": kind, "id": str(ident)}
    if kind == "story":
        from apps.social.visibility import visible_stories

        if visible_stories(user).filter(pk=ident).exists():
            return {"type": kind, "id": str(ident)}
    if kind == "order":
        from apps.orders.models import Order

        if Order.objects.filter(Q(buyer=user) | Q(seller=user), pk=ident).exists():
            return {"type": kind, "id": str(ident)}
    if kind == "appeal":
        from apps.marketplace.models import MarketplaceAppeal

        if MarketplaceAppeal.objects.filter(seller=user, pk=ident).exists():
            return {"type": kind, "id": str(ident)}
    if kind == "reminder":
        from .models import Reminder

        reminder = Reminder.objects.filter(user=user, pk=ident).first()
        if reminder:
            return {"type": kind, "id": str(ident)}
    return None
