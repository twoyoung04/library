import os
import secrets
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse

from django.core.exceptions import ImproperlyConfigured
from dotenv import dotenv_values

BASE_DIR = Path(__file__).resolve().parent.parent
IS_TEST_RUN = len(sys.argv) > 1 and sys.argv[1] == 'test'
if not IS_TEST_RUN:
    local_config = dotenv_values(BASE_DIR / '.env.local', interpolate=False)
    for name in ('DATABASE_URL', 'DATABASE_SSLMODE'):
        if local_config.get(name):
            os.environ.setdefault(name, local_config[name])
IS_PRODUCTION = not IS_TEST_RUN and os.environ.get('DJANGO_ENV') == 'production'
SECRET_KEY = os.environ.get('DJANGO_SECRET_KEY', '').strip()
if not SECRET_KEY:
    if IS_PRODUCTION:
        raise ImproperlyConfigured('Set DJANGO_SECRET_KEY in the production environment.')
    key_file = BASE_DIR / '.secret_key'
    if not key_file.exists():
        key_file.write_text(secrets.token_urlsafe(48))
        key_file.chmod(0o600)
    SECRET_KEY = key_file.read_text().strip()
SECRET_KEY_FALLBACKS = [key for key in os.environ.get('DJANGO_SECRET_KEY_FALLBACKS', '').split(',') if key]
DEBUG = not IS_PRODUCTION and os.environ.get('DJANGO_DEBUG', '1') == '1'
ALLOWED_HOSTS = [v.strip() for v in os.environ.get(
    'DJANGO_ALLOWED_HOSTS', 'localhost,127.0.0.1').split(',') if v.strip()]
CSRF_TRUSTED_ORIGINS = [v.strip() for v in os.environ.get(
    'DJANGO_CSRF_TRUSTED_ORIGINS', '').split(',') if v.strip()]
# Enable only behind our proxy, which overwrites X-Forwarded-Proto.
if IS_PRODUCTION:
    SECURE_PROXY_SSL_HEADER = ('HTTP_X_FORWARDED_PROTO', 'https')
    SECURE_SSL_REDIRECT = True

INSTALLED_APPS = [
    'django.contrib.admin', 'django.contrib.auth', 'django.contrib.contenttypes',
    'django.contrib.sessions', 'django.contrib.messages', 'django.contrib.staticfiles',
    'catalog',
]
MIDDLEWARE = [
    'django.middleware.security.SecurityMiddleware',
    'django.contrib.sessions.middleware.SessionMiddleware',
    'django.middleware.common.CommonMiddleware',
    'django.middleware.csrf.CsrfViewMiddleware',
    'django.contrib.auth.middleware.AuthenticationMiddleware',
    'django.contrib.messages.middleware.MessageMiddleware',
    'django.middleware.clickjacking.XFrameOptionsMiddleware',
]
ROOT_URLCONF = 'library.urls'
TEMPLATES = [{
    'BACKEND': 'django.template.backends.django.DjangoTemplates',
    'DIRS': [BASE_DIR / 'templates'], 'APP_DIRS': True,
    'OPTIONS': {'context_processors': [
        'django.template.context_processors.request',
        'django.contrib.auth.context_processors.auth',
        'django.contrib.messages.context_processors.messages',
    ]},
}]
WSGI_APPLICATION = 'library.wsgi.application'
database_url = '' if IS_TEST_RUN else os.environ.get('DATABASE_URL', '').strip()
if not database_url and not IS_TEST_RUN:
    raise ImproperlyConfigured('Set DATABASE_URL in the environment or .env.local.')
if database_url:
    url = urlparse(database_url)
    if url.scheme not in ('postgres', 'postgresql') or not url.hostname or not url.path.strip('/'):
        raise ImproperlyConfigured('DATABASE_URL must be a PostgreSQL connection URL.')
    DATABASES = {'default': {
        'ENGINE': 'django.db.backends.postgresql',
        'NAME': unquote(url.path.lstrip('/')),
        'USER': unquote(url.username or ''),
        'PASSWORD': unquote(url.password or ''),
        'HOST': url.hostname,
        'PORT': url.port or 5432,
        'OPTIONS': {'sslmode': os.environ.get('DATABASE_SSLMODE', 'require')},
        'CONN_MAX_AGE': 60 if IS_PRODUCTION else 0,
        'CONN_HEALTH_CHECKS': True,
        'DISABLE_SERVER_SIDE_CURSORS': True,
    }}
else:
    DATABASES = {'default': {'ENGINE': 'django.db.backends.sqlite3', 'NAME': BASE_DIR / 'db.sqlite3'}}
AUTH_PASSWORD_VALIDATORS = [
    {'NAME': 'django.contrib.auth.password_validation.UserAttributeSimilarityValidator'},
    {'NAME': 'django.contrib.auth.password_validation.MinimumLengthValidator'},
    {'NAME': 'django.contrib.auth.password_validation.CommonPasswordValidator'},
    {'NAME': 'django.contrib.auth.password_validation.NumericPasswordValidator'},
]
LANGUAGE_CODE = 'zh-hans'
TIME_ZONE = 'Asia/Shanghai'
USE_I18N = True
USE_TZ = True
STATIC_URL = 'static/'
STATIC_ROOT = BASE_DIR / 'staticfiles'
DEFAULT_AUTO_FIELD = 'django.db.models.BigAutoField'
LOGIN_URL = 'login'
LOGIN_REDIRECT_URL = 'book_list'
LOGOUT_REDIRECT_URL = 'login'
SESSION_COOKIE_HTTPONLY = True
CSRF_COOKIE_HTTPONLY = True
SESSION_COOKIE_SECURE = not DEBUG
CSRF_COOKIE_SECURE = not DEBUG
CSRF_FAILURE_VIEW = 'library.views.csrf_failure'

# Credentials belong in the server environment, never in templates or URLs.
COS_ENABLED = os.environ.get('COS_ENABLED', '0') == '1'
COS_BUCKET = os.environ.get('COS_BUCKET', 'cover-1307828558')
COS_REGION = os.environ.get('COS_REGION', 'ap-shanghai')
COS_SECRET_ID = os.environ.get('COS_SECRET_ID', '')
COS_SECRET_KEY = os.environ.get('COS_SECRET_KEY', '')

COS_PUBLIC_BASE_URL = os.environ.get('COS_PUBLIC_BASE_URL') or (
    f'https://{COS_BUCKET}.cos.{COS_REGION}.myqcloud.com')

MOBILE_EMAIL_ENABLED = os.environ.get('MOBILE_EMAIL_ENABLED') == '1'
TENCENT_SES_SECRET_ID = os.environ.get('LIBRARY_TENCENT_SES_SECRET_ID', '').strip()
TENCENT_SES_SECRET_KEY = os.environ.get('LIBRARY_TENCENT_SES_SECRET_KEY', '').strip()
TENCENT_SES_REGION = os.environ.get('LIBRARY_TENCENT_SES_REGION', '').strip()
TENCENT_SES_TEMPLATE_ID = os.environ.get('LIBRARY_TENCENT_SES_TEMPLATE_ID', '').strip()
DEFAULT_FROM_EMAIL = os.environ.get('LIBRARY_EMAIL_FROM', '').strip()
LOGGING = {
    'version': 1, 'disable_existing_loggers': False,
    'handlers': {'account_email_console': {'class': 'logging.StreamHandler'}},
    'loggers': {'catalog.account_email': {
        'handlers': ['account_email_console'], 'level': 'INFO', 'propagate': False,
    }},
}

APPLE_CLIENT_ID = os.environ.get('LIBRARY_APPLE_CLIENT_ID', 'site.wuminglib.mylibrary')
APPLE_TEAM_ID = os.environ.get('LIBRARY_APPLE_TEAM_ID', '')
APPLE_KEY_ID = os.environ.get('LIBRARY_APPLE_KEY_ID', '')
APPLE_PRIVATE_KEY = os.environ.get('LIBRARY_APPLE_PRIVATE_KEY', '').replace('\\n', '\n')

# Public release contact information. Never infer personal details from Git metadata.
LIBRARY_SUPPORT_EMAIL = os.environ.get('LIBRARY_SUPPORT_EMAIL', '').strip()
LIBRARY_OPERATOR_NAME = os.environ.get('LIBRARY_OPERATOR_NAME', '').strip()
