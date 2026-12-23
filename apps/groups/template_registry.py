"""Configurable templates for Echo group workspaces.

The registry is deliberately data-only: adding a template does not create a
separate group engine or change existing memberships and conversations.
"""

from copy import deepcopy

GROUP_TEMPLATE_REGISTRY = {
    "religious": {
        "name": "Religious Groups",
        "description": ("A shared space for churches, mosques, ministries, fellowships and prayer groups."),
        "icon": "church",
        "sections": [
            "announcements",
            "prayer_requests",
            "events",
            "attendance",
            "audio_rooms",
            "polls",
            "library",
            "community_projects",
        ],
        "enabled_features": [
            "announcements",
            "prayer_requests",
            "events",
            "attendance",
            "polls",
            "library",
        ],
        "optional_features": ["audio_rooms", "community_projects"],
        "permissions": {
            "announcements": "admins",
            "polls": "admins",
            "prayer_requests": "members",
        },
        "onboarding": ["group_name"],
        "introduction_sections": [
            "announcements",
            "prayer_requests",
            "events",
            "audio_rooms",
            "polls",
        ],
    },
    "academic": {
        "name": "Academic Groups",
        "description": "Study, research and collaborate with classmates and academic teams.",
        "icon": "school",
        "sections": [
            "library",
            "assignments",
            "research",
            "study_schedules",
            "polls",
            "tasks",
            "voice_discussions",
        ],
        "enabled_features": ["library", "assignments", "research", "polls", "tasks"],
        "optional_features": ["study_schedules", "voice_discussions"],
        "permissions": {
            "assignments": "admins",
            "polls": "members",
            "library": "members",
        },
        "onboarding": ["group_name"],
        "introduction_sections": ["assignments", "research", "library", "polls"],
    },
    "osusu": {
        "name": "Osusu Groups",
        "description": "Organize savings cycles and contribution records with clear member visibility.",
        "icon": "savings",
        "sections": [
            "contributions",
            "savings_schedules",
            "member_records",
            "payment_confirmations",
            "financial_summaries",
            "polls",
            "history",
        ],
        "enabled_features": [
            "contributions",
            "savings_schedules",
            "member_records",
            "payment_confirmations",
            "financial_summaries",
            "history",
            "polls",
        ],
        "optional_features": ["polls"],
        "permissions": {
            "financial_records": "authorized_members",
            "payment_confirmation": "verified_integrations_only",
            "polls": "members",
        },
        "onboarding": ["group_name"],
        "introduction_sections": [
            "contributions",
            "savings_schedules",
            "financial_summaries",
            "polls",
        ],
    },
    "business": {
        "name": "Business Groups",
        "description": "Coordinate staff, meetings, operations and business targets.",
        "icon": "business",
        "sections": [
            "announcements",
            "tasks",
            "meetings",
            "documents",
            "sales_targets",
            "polls",
            "updates",
        ],
        "enabled_features": [
            "announcements",
            "tasks",
            "meetings",
            "documents",
            "polls",
            "updates",
        ],
        "optional_features": ["sales_targets"],
        "permissions": {
            "announcements": "admins",
            "tasks": "admins",
            "polls": "admins",
        },
        "onboarding": ["group_name"],
        "introduction_sections": ["tasks", "meetings", "documents", "updates", "polls"],
    },
    "family": {
        "name": "Family Groups",
        "description": "Keep family announcements, celebrations, reunions and shared plans together.",
        "icon": "family",
        "sections": [
            "announcements",
            "birthdays",
            "calendar",
            "responsibilities",
            "events",
            "polls",
        ],
        "enabled_features": ["announcements", "birthdays", "calendar", "events"],
        "optional_features": ["responsibilities", "polls"],
        "permissions": {"announcements": "admins", "polls": "members"},
        "onboarding": ["group_name"],
        "introduction_sections": ["announcements", "birthdays", "events", "polls"],
    },
    "community": {
        "name": "Community Groups",
        "description": "Organize local initiatives, volunteers, projects and community events.",
        "icon": "groups",
        "sections": [
            "announcements",
            "projects",
            "volunteers",
            "events",
            "fundraising",
            "tasks",
            "polls",
            "library",
            "audio_rooms",
        ],
        "enabled_features": [
            "announcements",
            "projects",
            "volunteers",
            "events",
            "tasks",
            "polls",
            "library",
        ],
        "optional_features": ["fundraising", "audio_rooms"],
        "permissions": {"announcements": "admins", "polls": "members"},
        "onboarding": ["group_name"],
        "introduction_sections": ["announcements", "projects", "events", "tasks", "polls", "library"],
    },
    "association": {
        "name": "Association Groups",
        "description": "Manage membership, official notices, elections and organizational decisions.",
        "icon": "account-group",
        "sections": [
            "membership",
            "applications",
            "announcements",
            "elections",
            "candidate_profiles",
            "voting",
            "resolutions",
            "polls",
        ],
        "enabled_features": [
            "membership",
            "applications",
            "announcements",
            "elections",
            "candidate_profiles",
            "voting",
            "resolutions",
        ],
        "optional_features": ["polls"],
        "permissions": {
            "elections": "election_officers",
            "voting": "eligible_members",
            "resolutions": "admins",
        },
        "onboarding": ["group_name"],
        "introduction_sections": ["membership", "elections", "announcements", "resolutions"],
    },
    "project": {
        "name": "Project Groups",
        "description": "Plan milestones, assign work and track shared deliverables.",
        "icon": "assignment",
        "sections": [
            "milestones",
            "tasks",
            "deliverables",
            "progress_updates",
            "documents",
            "deadlines",
            "polls",
        ],
        "enabled_features": [
            "milestones",
            "tasks",
            "deliverables",
            "progress_updates",
            "documents",
            "polls",
        ],
        "optional_features": ["deadlines"],
        "permissions": {"milestones": "admins", "tasks": "admins", "polls": "members"},
        "onboarding": ["group_name"],
        "introduction_sections": ["milestones", "tasks", "deliverables", "documents", "polls"],
    },
    "sports": {
        "name": "Sports Groups",
        "description": "Coordinate teams, fixtures, training, competitions and player selection.",
        "icon": "sports",
        "sections": [
            "fixtures",
            "training",
            "announcements",
            "attendance",
            "competitions",
            "player_coordination",
            "team_polls",
        ],
        "enabled_features": [
            "fixtures",
            "training",
            "announcements",
            "attendance",
            "competitions",
            "polls",
        ],
        "optional_features": ["player_coordination", "team_polls"],
        "permissions": {"fixtures": "admins", "team_polls": "coaches_and_admins"},
        "onboarding": ["group_name"],
        "introduction_sections": [
            "fixtures",
            "training",
            "competitions",
            "attendance",
            "polls",
        ],
    },
    "events": {
        "name": "Events & Planning Groups",
        "description": (
            "Bring event schedules, budgets, venue choices and responsibilities into one workspace."
        ),
        "icon": "event",
        "sections": [
            "event_schedule",
            "tasks",
            "budget",
            "attendance",
            "venue_selection",
            "responsibilities",
            "polls",
        ],
        "enabled_features": [
            "event_schedule",
            "tasks",
            "attendance",
            "venue_selection",
            "polls",
        ],
        "optional_features": ["budget", "responsibilities"],
        "permissions": {"budget": "authorized_members", "polls": "members"},
        "onboarding": ["group_name"],
        "introduction_sections": [
            "event_schedule",
            "tasks",
            "venue_selection",
            "attendance",
            "polls",
        ],
    },
}

# Existing records keep their stored identifiers; these aliases only affect
# display/configuration and allow old clients to continue reading them.
LEGACY_TEMPLATE_ALIASES = {
    "church": "religious",
    "general": "community",
}

GROUP_TYPE_CHOICES = [(key, value["name"]) for key, value in GROUP_TEMPLATE_REGISTRY.items()] + [
    ("church", "Church / Religious (legacy)"),
    ("general", "General (legacy)"),
]


def get_group_template(template_id):
    """Return a defensive copy of a known template or its legacy equivalent."""
    resolved = LEGACY_TEMPLATE_ALIASES.get(template_id, template_id)
    template = GROUP_TEMPLATE_REGISTRY.get(resolved)
    if template is None:
        return None
    return {"id": resolved, **deepcopy(template)}


def public_group_templates():
    """Return serializable template metadata for the mobile creation flow."""
    return [get_group_template(template_id) for template_id in GROUP_TEMPLATE_REGISTRY]
