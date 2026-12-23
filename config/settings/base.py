"""
Base Django settings for the Sankofa Connect backend.

Shared by all environments (dev/staging/prod). Environment-specific
overrides live in dev.py / prod.py. NEVER hardcode secrets here -
everything sensitive is read from environment variables via django-environ.
"""

from datetime import timedelta
from pathlib import Path

import environ

from apps.core.branding import NAME

# ---------------------------------------------------------------------------
# Paths & environment loading
# ---------------------------------------------------------------------------
BASE_DIR = Path(__file__).resolve().parent.parent.parent

env = environ.Env(
    DEBUG=(bool, False),
)

# Read .env file if present (never committed - see .env.example)
ENV_FILE = BASE_DIR / ".env"
if ENV_FILE.exists():
    environ.Env.read_env(str(ENV_FILE))

# ---------------------------------------------------------------------------
# Core security settings (values sourced from environment)
# ---------------------------------------------------------------------------
SECRET_KEY = env("DJANGO_SECRET_KEY", default="unsafe-dev-only-change-me")
DEBUG = env.bool("DJANGO_DEBUG", default=False)
ALLOWED_HOSTS = env.list("DJANGO_ALLOWED_HOSTS", default=["localhost", "127.0.0.1"])

# ---------------------------------------------------------------------------
# Application definition
# ---------------------------------------------------------------------------
# Sprint 4: "daphne" MUST be the first entry in INSTALLED_APPS, ahead of
# "django.contrib.staticfiles". Daphne ships a runserver management command
# override that replaces Django's default WSGI dev server with an
# ASGI/Daphne server (so `manage.py runserver` can serve WebSocket
# connections too), and Django only picks up that override if "daphne"
# is discovered before "django.contrib.staticfiles" (whose own runserver
# override would otherwise win). This does NOT affect production, where
# a real ASGI server (daphne/uvicorn) is invoked directly against
# config.asgi:application.
DAPHNE_APPS = [
    "daphne",
]

DJANGO_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
]

THIRD_PARTY_APPS = [
    "rest_framework",
    "rest_framework_simplejwt",
    "rest_framework_simplejwt.token_blacklist",  # refresh token rotation/revocation store
    "corsheaders",
    # Sprint 4: WebSocket support for real-time messaging (typing
    # indicators, presence, live message delivery).
    "channels",
]

# Modular monolith: every business capability lives in its own Django app
# under apps/. Keep this list alphabetically grouped by domain area so it
# stays reviewable as the product grows.
LOCAL_APPS = [
    "apps.core",  # shared utilities, base models, mixins
    "apps.country_config",  # multi-country configuration (currency, providers, limits)
    "apps.authentication",  # login, OTP, sessions, device management
    "apps.users",  # core user account records
    "apps.profiles",  # public profile data
    "apps.contacts",  # contact/address book & relationships
    "apps.messaging",  # 1:1 chat
    "apps.groups",  # group chat
    "apps.calls",  # voice/video call signaling metadata
    "apps.social",  # feed, posts, reactions
    "apps.stories",  # stories/status
    "apps.marketplace",  # listings, categories, search
    "apps.businesses",  # business accounts
    "apps.orders",  # marketplace orders
    "apps.wallet",  # user wallet balances (read-model over ledger)
    "apps.ledger",  # append-only financial ledger (source of truth)
    "apps.payments",  # payment provider integration layer
    "apps.gifts",  # virtual gifts / creator economy
    "apps.notifications",  # push/in-app notifications
    "apps.moderation",  # content & user moderation
    "apps.administration",  # admin/back-office operations
    "apps.analytics",  # event tracking & reporting
]

INSTALLED_APPS = DAPHNE_APPS + DJANGO_APPS + THIRD_PARTY_APPS + LOCAL_APPS

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "corsheaders.middleware.CorsMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
    "apps.core.middleware.RequestIDMiddleware",
    "apps.core.privacy.PrivateResponseMiddleware",
]

ROOT_URLCONF = "config.urls"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "apps.core.branding.brand_context",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ],
        },
    },
]

WSGI_APPLICATION = "config.wsgi.application"
ASGI_APPLICATION = "config.asgi.application"

# ---------------------------------------------------------------------------
# Database (PostgreSQL) - credentials from environment only
# ---------------------------------------------------------------------------
DATABASES = {
    "default": env.db(
        "DATABASE_URL",
        default="postgres://sankofa_admin:sankofa_dev_pass_2025@127.0.0.1:5432/sankofa_db",
    )
}

# ---------------------------------------------------------------------------
# Cache / Redis
# ---------------------------------------------------------------------------
REDIS_URL = env("REDIS_URL", default="redis://127.0.0.1:6379/0")
# The free Redis service has a strict client limit. Bound both independent
# connection pools so bursts of HTTP cache operations and WebSocket traffic
# cannot exhaust every server-side client slot.
REDIS_CACHE_MAX_CONNECTIONS = env.int("REDIS_CACHE_MAX_CONNECTIONS", default=4)
REDIS_CHANNEL_MAX_CONNECTIONS = env.int("REDIS_CHANNEL_MAX_CONNECTIONS", default=8)
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",
        "LOCATION": REDIS_URL,
        "OPTIONS": {
            "pool_class": "redis.BlockingConnectionPool",
            "max_connections": REDIS_CACHE_MAX_CONNECTIONS,
            "timeout": 1,
        },
    }
}

# ---------------------------------------------------------------------------
# Channels (Sprint 4: WebSocket real-time messaging)
# ---------------------------------------------------------------------------
# Reuse a bounded Redis pool per ASGI event loop. Without max_connections,
# the pool can grow with request concurrency until a small hosted Redis plan
# rejects new clients for the entire API.
CHANNEL_LAYERS = {
    "default": {
        "BACKEND": "channels_redis.core.RedisChannelLayer",
        "CONFIG": {
            "hosts": [
                {
                    "address": REDIS_URL,
                    "max_connections": REDIS_CHANNEL_MAX_CONNECTIONS,
                }
            ],
        },
    }
}

# ---------------------------------------------------------------------------
# Auth
# ---------------------------------------------------------------------------
AUTH_USER_MODEL = "users.User"

AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator"},
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator", "OPTIONS": {"min_length": 10}},
    {"NAME": "apps.authentication.validators.PasswordCompositionValidator"},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]

# ---------------------------------------------------------------------------
# DRF & JWT
# ---------------------------------------------------------------------------
REST_FRAMEWORK = {
    "EXCEPTION_HANDLER": "apps.core.exceptions.custom_exception_handler",
    "DEFAULT_AUTHENTICATION_CLASSES": ("apps.authentication.backends.SessionJWTAuthentication",),
    "DEFAULT_PERMISSION_CLASSES": ("rest_framework.permissions.IsAuthenticated",),
    "DEFAULT_THROTTLE_CLASSES": (
        "rest_framework.throttling.AnonRateThrottle",
        "rest_framework.throttling.UserRateThrottle",
    ),
    # Baseline global rates (security.md §4). Sensitive auth endpoints
    # (OTP request, login, password reset) use dedicated scoped throttle
    # classes on top of these - see apps.authentication.throttling.
    "DEFAULT_THROTTLE_RATES": {
        "anon": "30/minute",
        "user": "120/minute",
        "otp_request": "3/hour",
        "otp_request_ip": "10/hour",
        "otp_verify": "10/hour",
        "login": "5/15min",  # 5 requests per 15 minutes - see apps.authentication.throttling
        "password_reset_request": "3/hour",
        # Sprint 3: user search can be abused for enumeration/scraping at
        # volume, so it gets a tighter authenticated-user-scoped rate
        # limit than the baseline "user" throttle - see
        # apps.profiles.throttling.SearchThrottle.
        "profile_search": "30/minute",
        # Sprint 4: messaging - search scoped tighter than the baseline
        # "user" rate; send is generous (normal chat usage sends many
        # small requests) but still bounded to blunt spam/abuse.
        "message_search": "30/minute",
        "message_send": "120/minute",
    },
    "DEFAULT_RENDERER_CLASSES": ("rest_framework.renderers.JSONRenderer",),
}

SIMPLE_JWT = {
    "ACCESS_TOKEN_LIFETIME": timedelta(minutes=15),
    "REFRESH_TOKEN_LIFETIME": timedelta(days=30),
    "ROTATE_REFRESH_TOKENS": True,
    "BLACKLIST_AFTER_ROTATION": True,
    "UPDATE_LAST_LOGIN": True,
}

# ---------------------------------------------------------------------------
# Authentication module configuration (Sprint 2)
# ---------------------------------------------------------------------------
# OTP delivery provider: "console" logs the code (dev/sandbox - no real SMS
# gateway contracted yet, see external-services.md); swap to a real SMS
# provider adapter later via this single env-driven setting, never by
# changing call sites (mirrors the mock-payment-provider pattern from
# Sprint 0's decisions.md).
OTP_PROVIDER = env("OTP_PROVIDER", default="console")
OTP_CODE_LENGTH = 6
OTP_TTL_MINUTES = 5
OTP_MAX_ATTEMPTS = 5
# Cooldown between two OTP requests for the same phone number, independent
# of the hourly throttle rate above - prevents rapid re-request spam.
OTP_RESEND_COOLDOWN_SECONDS = 60

# ---------------------------------------------------------------------------
# Email (Sprint 4) - used by the "smtp" OTP provider (apps.authentication.
# providers.smtp_email.SMTPEmailOTPProvider) to actually deliver OTP codes
# by email instead of only logging them. Defaults to Django's console
# email backend so an unconfigured environment keeps working exactly like
# before (codes land in the server log) rather than raising at send time.
# Set EMAIL_HOST_USER/EMAIL_HOST_PASSWORD (and flip EMAIL_BACKEND via
# DJANGO_EMAIL_BACKEND) to actually send real email through an SMTP
# provider (Gmail SMTP, SendGrid SMTP relay, Amazon SES SMTP, etc).
EMAIL_BACKEND = env(
    "DJANGO_EMAIL_BACKEND",
    default="django.core.mail.backends.console.EmailBackend",
)
EMAIL_HOST = env("EMAIL_HOST", default="")
EMAIL_PORT = env.int("EMAIL_PORT", default=587)
EMAIL_HOST_USER = env("EMAIL_HOST_USER", default="")
EMAIL_HOST_PASSWORD = env("EMAIL_HOST_PASSWORD", default="")
EMAIL_USE_TLS = env.bool("EMAIL_USE_TLS", default=True)
EMAIL_USE_SSL = env.bool("EMAIL_USE_SSL", default=False)
DEFAULT_FROM_EMAIL = env("DEFAULT_FROM_EMAIL", default=f"{NAME} <no-reply@sankofaconnect.com>")

# ---------------------------------------------------------------------------
# Twilio (Sprint 4) - used by the "twilio" OTP provider (apps.authentication.
# providers.twilio_sms.TwilioSMSProvider) to actually deliver OTP codes by
# SMS instead of only logging them. Leave blank in dev/sandbox - the
# provider falls back to logging (like ConsoleOTPProvider) whenever
# credentials are missing, so OTP_PROVIDER=twilio is always safe to set
# even before a real Twilio account exists.
TWILIO_ACCOUNT_SID = env("TWILIO_ACCOUNT_SID", default="")
TWILIO_AUTH_TOKEN = env("TWILIO_AUTH_TOKEN", default="")
TWILIO_FROM_NUMBER = env("TWILIO_FROM_NUMBER", default="")

# ---------------------------------------------------------------------------
# CORS - locked down by default, override per environment
# ---------------------------------------------------------------------------
CORS_ALLOWED_ORIGINS = env.list("CORS_ALLOWED_ORIGINS", default=[])
CORS_ALLOW_CREDENTIALS = True

# ---------------------------------------------------------------------------
# Internationalization
# ---------------------------------------------------------------------------
LANGUAGE_CODE = "en-us"
TIME_ZONE = "UTC"
USE_I18N = True
USE_TZ = True

# ---------------------------------------------------------------------------
# Static / media
# ---------------------------------------------------------------------------
STATIC_URL = "static/"
STATIC_ROOT = BASE_DIR / "staticfiles"
MEDIA_URL = "media/"
MEDIA_ROOT = BASE_DIR / "media"

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

# ---------------------------------------------------------------------------
# Object storage (S3-compatible) - configured via env, not used until
# a storage backend module wires it up (future sprint).
# ---------------------------------------------------------------------------
AWS_STORAGE_BUCKET_NAME = env("AWS_STORAGE_BUCKET_NAME", default="")
AWS_S3_ENDPOINT_URL = env("AWS_S3_ENDPOINT_URL", default="")
AWS_ACCESS_KEY_ID = env("AWS_ACCESS_KEY_ID", default="")
AWS_SECRET_ACCESS_KEY = env("AWS_SECRET_ACCESS_KEY", default="")
AWS_S3_REGION_NAME = env("AWS_S3_REGION_NAME", default="")

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "formatters": {
        "verbose": {
            "format": "[{asctime}] {levelname} {name}: {message}",
            "style": "{",
        },
    },
    "handlers": {
        "console": {
            "class": "logging.StreamHandler",
            "formatter": "verbose",
        },
    },
    "root": {
        "handlers": ["console"],
        "level": "INFO",
    },
    "loggers": {
        "django": {
            "handlers": ["console"],
            "level": env("DJANGO_LOG_LEVEL", default="INFO"),
            "propagate": False,
        },
        "apps": {
            "handlers": ["console"],
            "level": "DEBUG",
            "propagate": False,
        },
    },
}

# Financial transfers stay disabled until settlement, KYC and provider testing are complete.
WALLET_TRANSFERS_ENABLED = env.bool("WALLET_TRANSFERS_ENABLED", default=False)
BIRTHDAY_GIFTS_ENABLED = env.bool("BIRTHDAY_GIFTS_ENABLED", default=False)
BIRTHDAY_GIFT_PLATFORM_WALLET_ID = env.str("BIRTHDAY_GIFT_PLATFORM_WALLET_ID", default="")
BIRTHDAY_GIFT_CREATOR_POOL_WALLET_ID = env.str("BIRTHDAY_GIFT_CREATOR_POOL_WALLET_ID", default="")
EMAIL_TIMEOUT = 15
DATA_UPLOAD_MAX_MEMORY_SIZE = 2 * 1024 * 1024

# Opt-in: requires Firebase server credentials and a scheduled delivery worker.
PUSH_NOTIFICATIONS_ENABLED = env.bool("PUSH_NOTIFICATIONS_ENABLED", default=False)
REMINDER_PUSH_ENABLED = env.bool("REMINDER_PUSH_ENABLED", default=False)

PHONE_OTP_ENABLED = env.bool("PHONE_OTP_ENABLED", default=False)
EMAIL_OTP_ENABLED = env.bool("EMAIL_OTP_ENABLED", default=False)
