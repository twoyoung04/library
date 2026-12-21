import secrets
from datetime import timedelta
from uuid import uuid4

from django.conf import settings
from django.contrib.auth import get_user_model
from django.contrib.auth.hashers import make_password, verify_password
from django.contrib.auth.password_validation import validate_password
from django.core import signing
from django.core.exceptions import ValidationError
from django.core.validators import validate_email
from django.db import IntegrityError, transaction
from django.http import JsonResponse
from django.utils import timezone
from django.utils.crypto import constant_time_compare, salted_hmac
from django.views.decorators.csrf import csrf_exempt

from . import account_email, apple_login
from .mobile_api import failure, issue_session, mobile_endpoint, payload, token_digest
from .models import AuthRateWindow, EmailLoginChallenge, LoginIdentity, MobileToken

EMAIL = LoginIdentity.Provider.EMAIL
APPLE = LoginIdentity.Provider.APPLE
User = get_user_model()
# Internal purpose only. It must never be accepted as a client-supplied purpose.
LEGACY_SIGNUP = 'legacy-signup'


def public_account_endpoint(method):
    def decorator(view):
        @csrf_exempt
        def endpoint(request):
            if request.method != method:
                response = failure('不支持此请求方法。', 405)
                response['Allow'] = method
                return response
            try:
                return view(request)
            except ValueError as exc:
                return failure(str(exc))
        return endpoint
    return decorator


def _email(data):
    raw = data.get('email')
    email = raw.strip().lower() if isinstance(raw, str) else ''
    try:
        if len(email) > 254:
            raise ValidationError('invalid length')
        validate_email(email)
    except ValidationError as exc:
        raise ValueError('请输入有效的邮箱地址。') from exc
    return email


def _code_digest(key, code, purpose):
    if purpose != 'login':
        key = f'{purpose}:{key}'
    return salted_hmac('mobile-email-code', f'{key}:{code}', algorithm='sha256').hexdigest()


def _rate_limit(key, maximum):
    now = timezone.now()
    with transaction.atomic():
        window, _ = AuthRateWindow.objects.select_for_update().get_or_create(
            key=token_digest(key), defaults={'started_at': now},
        )
        if window.started_at <= now - timedelta(hours=1):
            window.started_at, window.count = now, 0
        if window.count >= maximum:
            return False
        window.count += 1
        window.save(update_fields=['started_at', 'count'])
        return True


def _ip(request):
    # Only the production reverse proxy is configured to overwrite this header.
    if settings.IS_PRODUCTION and request.META.get('HTTP_X_REAL_IP'):
        return request.META['HTTP_X_REAL_IP']
    return request.META.get('REMOTE_ADDR', '')


@public_account_endpoint('GET')
def capabilities(request):
    return JsonResponse({
        'email': account_email.enabled(), 'apple': apple_login.enabled(), 'email_password': True,
    })


@public_account_endpoint('POST')
def send_code(request):
    if not account_email.enabled():
        return failure('邮箱登录暂不可用。', 503)
    data = payload(request)
    email = _email(data)
    purpose = data.get('purpose', 'login')
    if purpose not in ('login', 'register', 'reset'):
        return failure('验证码用途无效。')
    key = token_digest(email)
    if not _rate_limit('email-ip:' + _ip(request), 30) or not _rate_limit('email:' + key, 8):
        return failure('发送过于频繁，请稍后再试。', 429)
    code = f'{secrets.randbelow(1_000_000):06d}'
    now = timezone.now()
    # The old client sends only an email. Freeze eligibility at issuance, not
    # redemption: explicit login codes and pre-upgrade codes cannot create users.
    if set(data) == {'email'} and not LoginIdentity.objects.filter(provider=EMAIL, subject=email).exists():
        purpose = LEGACY_SIGNUP
    if purpose == 'reset':
        # A code must not follow an address to a different account after rebinding.
        identity = LoginIdentity.objects.filter(provider=EMAIL, subject=email).first()
        purpose = _reset_scope(identity)
    digest = _code_digest(key, code, purpose)
    with transaction.atomic():
        challenge, _ = EmailLoginChallenge.objects.select_for_update().get_or_create(key=key)
        if challenge.sent_at and challenge.sent_at > now - timedelta(seconds=60):
            return failure('请等待 60 秒后再发送。', 429)
        challenge.digest, challenge.sent_at, challenge.attempts = digest, now, 0
        challenge.save(update_fields=['digest', 'sent_at', 'attempts'])
    try:
        account_email.send_login_code(email, code)
    except account_email.EmailUnavailable:
        EmailLoginChallenge.objects.filter(key=key, digest=digest).update(digest='', sent_at=None)
        return failure('邮件暂时无法发送，请稍后重试。', 503)
    return JsonResponse({'ok': True})


def _reset_scope(identity):
    return f'reset:{identity.pk if identity else "unbound"}'


def _verify_code(email, value, *purposes):
    """Consume at most one challenge and count one attempt across accepted purposes."""
    if not isinstance(value, str) or len(value) != 6 or not value.isascii() or not value.isdigit():
        return None
    key = token_digest(email)
    with transaction.atomic():
        challenge = EmailLoginChallenge.objects.select_for_update().filter(key=key).first()
        if (not challenge or not challenge.digest or not challenge.sent_at
                or challenge.sent_at <= timezone.now() - timedelta(minutes=10) or challenge.attempts >= 5):
            return None
        challenge.attempts += 1
        matched = None
        for purpose in purposes:
            if constant_time_compare(challenge.digest, _code_digest(key, value, purpose)):
                matched = purpose
        if matched is not None:
            challenge.digest = ''
        challenge.save(update_fields=['digest', 'attempts'])
        return matched


def _identity_session(provider, subject, encrypted_token='', owner=None, expected_username=None):
    try:
        with transaction.atomic():
            existing = LoginIdentity.objects.filter(provider=provider, subject=subject).first()
            if expected_username and (not existing or existing.user.get_username() != expected_username):
                return failure('请使用当前书库所属的账号验证。', 401)
            if owner:
                user = User.objects.select_for_update().filter(pk=owner.pk, is_active=True).first()
                if not user:
                    return failure('请重新登录。', 401)
                if existing and existing.user_id != user.pk:
                    return failure('此登录方式已绑定另一个账号。', 409)
                if LoginIdentity.objects.filter(user=user, provider=provider).exclude(
                    subject=subject
                ).exists():
                    return failure('此账号已绑定其他账号，请先解绑。', 409)
            elif existing:
                user = User.objects.select_for_update().filter(pk=existing.user_id, is_active=True).first()
                if not user or not LoginIdentity.objects.filter(
                    user=user, provider=provider, subject=subject
                ).exists():
                    return failure('登录方式已更新，请重新验证。', 403)
            elif provider == EMAIL:
                return failure('此邮箱尚未绑定账号。新用户请先注册，已有书库请登录原账号后绑定。', 409)
            else:
                user = User.objects.create_user(username='library-' + uuid4().hex)
            LoginIdentity.objects.update_or_create(user=user, provider=provider, defaults={
                'subject': subject, 'encrypted_refresh_token': encrypted_token,
            })
            return JsonResponse({'ok': True}) if owner else issue_session(user)
    except IntegrityError:
        return failure('登录方式已被使用，请重新验证。', 409)


def _fresh(request):
    return request.mobile_token.created_at >= timezone.now() - timedelta(minutes=10)


def _email_finish(request, owner=None):
    if not account_email.enabled():
        return failure('邮箱登录暂不可用。', 503)
    data = payload(request)
    email = _email(data)
    verified = _verify_code(email, data.get('code'), 'login', LEGACY_SIGNUP)
    if verified is None:
        return failure('验证码错误或已过期，请重新获取。', 400)
    if verified == LEGACY_SIGNUP and owner is None:
        if 'expected_username' in data:
            return failure('请使用当前书库所属的账号验证。', 401)
        if set(data) != {'email', 'code'}:
            return failure('请重新获取验证码。', 400)
        # Create only. A binding made while the code was in flight must not
        # turn the signup into a login to someone else's existing library.
        return _create_email_session(email, password_hash='')
    return _identity_session(EMAIL, email, owner=owner, expected_username=data.get('expected_username'))


@public_account_endpoint('POST')
def email_login(request):
    return _email_finish(request)


@mobile_endpoint({'POST'})
def email_bind(request):
    return _email_finish(request, request.mobile_user)


def _password(data, email, *, setting=False):
    value = data.get('password')
    if not isinstance(value, str) or not 1 <= len(value) <= 128 or not value.strip():
        raise ValueError('请输入密码，最多 128 个字符。')
    try:
        value.encode('utf-8')
    except UnicodeEncodeError as exc:
        raise ValueError('密码包含无效字符。') from exc
    if setting:
        try:
            validate_password(value, user=User(email=email))
        except ValidationError as exc:
            raise ValueError(' '.join(exc.messages)) from exc
    return value


def _locked_owner(identity, expected):
    if not identity:
        return None
    user = User.objects.select_for_update().filter(pk=identity.user_id, is_active=True).first()
    if not user or (expected is not None and expected != user.get_username()):
        return None
    # Binding, unbinding and reset all lock this user before changing the identity.
    if LoginIdentity.objects.filter(
        pk=identity.pk, user=user, provider=EMAIL, subject=identity.subject, password_hash=identity.password_hash,
    ).exists():
        return user
    return None


@public_account_endpoint('POST')
def password_login(request):
    data = payload(request)
    email = _email(data)
    password = _password(data, email)
    if not _rate_limit('password-ip:' + _ip(request), 60) or not _rate_limit('password:' + email, 10):
        return failure('尝试次数过多，请稍后重试或使用验证码登录。', 429)
    identity = LoginIdentity.objects.filter(provider=EMAIL, subject=email).first()
    # Django runs a dummy hash for unknown addresses and unset passwords.
    correct, upgrade = verify_password(password, identity.password_hash if identity else '')
    if correct:
        with transaction.atomic():
            user = _locked_owner(identity, data.get('expected_username'))
            if user:
                if upgrade:
                    identity.password_hash = make_password(password)
                    identity.save(update_fields=['password_hash'])
                return issue_session(user)
    return failure('邮箱或密码错误，请重试或使用验证码登录。', 401)


@public_account_endpoint('POST')
def email_register(request):
    if not account_email.enabled():
        return failure('邮箱验证暂不可用。', 503)
    data = payload(request)
    if 'expected_username' in data:
        return failure('验证账号时不能注册。')
    email = _email(data)
    password = _password(data, email, setting=True)
    if not _verify_code(email, data.get('code'), 'register'):
        return failure('验证码错误或已过期，请重新获取。')
    if LoginIdentity.objects.filter(provider=EMAIL, subject=email).exists():
        return failure('此邮箱已绑定账号，请登录或重置密码。', 409)
    return _create_email_session(email, password_hash=make_password(password))


def _create_email_session(email, *, password_hash):
    try:
        with transaction.atomic():
            user = User.objects.create_user(username='library-' + uuid4().hex)
            LoginIdentity.objects.create(user=user, provider=EMAIL, subject=email, password_hash=password_hash)
            return issue_session(user)
    except IntegrityError:
        return failure('此邮箱已绑定账号，请登录或重置密码。', 409)


@public_account_endpoint('POST')
def password_reset(request):
    if not account_email.enabled():
        return failure('邮箱验证暂不可用。', 503)
    data = payload(request)
    email = _email(data)
    password = _password(data, email, setting=True)
    identity = LoginIdentity.objects.filter(provider=EMAIL, subject=email).first()
    if not _verify_code(email, data.get('code'), _reset_scope(identity)):
        return failure('验证码错误或已过期，请重新获取。')
    with transaction.atomic():
        user = _locked_owner(identity, data.get('expected_username'))
        if not user:
            return failure('请使用当前账号已绑定的邮箱，或先注册新账号。', 401)
        identity.password_hash = make_password(password)
        identity.save(update_fields=['password_hash'])
        MobileToken.objects.filter(user=user).delete()
        return issue_session(user)


def _apple_challenge(owner_key):
    if not apple_login.enabled():
        return failure('Apple 登录暂不可用。', 503)
    nonce = secrets.token_urlsafe(32)
    challenge = signing.dumps({'nonce': nonce, 'owner': owner_key}, salt='mobile-apple-login')
    return JsonResponse({'nonce': nonce, 'challenge': challenge})


@public_account_endpoint('POST')
def apple_challenge(request):
    if not _rate_limit('apple-ip:' + _ip(request), 45):
        return failure('尝试次数过多，请稍后重试。', 429)
    return _apple_challenge(None)


@mobile_endpoint({'POST'})
def apple_bind_challenge(request):
    return _apple_challenge(request.mobile_token.pk)


def _apple_finish(request, owner=None):
    if not apple_login.enabled():
        return failure('Apple 登录暂不可用。', 503)
    if not _rate_limit('apple-verify-ip:' + _ip(request), 60):
        return failure('尝试次数过多，请稍后重试。', 429)
    data = payload(request)
    try:
        fields = [data.get(name) for name in ('challenge', 'identity_token', 'authorization_code')]
        if not all(isinstance(field, str) and 0 < len(field) <= 8192 for field in fields):
            raise signing.BadSignature()
        challenge, identity_token, code = fields
        decoded = signing.loads(challenge, salt='mobile-apple-login', max_age=300)
        if decoded['owner'] != (request.mobile_token.pk if owner else None):
            raise signing.BadSignature()
        subject, token = apple_login.verify(identity_token, code, decoded['nonce'])
    except signing.BadSignature:
        return failure('Apple 授权已失效，请重试。', 400)
    except apple_login.AppleUnavailable:
        return failure('暂时无法连接 Apple，请稍后再试。', 503)
    return _identity_session(APPLE, subject, token, owner=owner, expected_username=data.get('expected_username'))


@public_account_endpoint('POST')
def apple_sign_in(request):
    return _apple_finish(request)


@mobile_endpoint({'POST'})
def apple_bind(request):
    return _apple_finish(request, request.mobile_user)


@mobile_endpoint({'GET'})
def identities(request):
    bound = {item.provider: item for item in LoginIdentity.objects.filter(user=request.mobile_user)}
    email = bound.get(EMAIL)
    return JsonResponse({'email': email.subject if email else None, 'apple': APPLE in bound,
                         'has_email_password': bool(email and email.password_hash),
                         'has_password': request.mobile_user.has_usable_password(), 'recently_verified': _fresh(request)})


def _unbind(request, provider):
    if not _fresh(request):
        return failure('请先重新验证当前账号，再解绑登录方式。', 403)
    if payload(request).get('confirm') is not True:
        return failure('请确认解绑。')
    with transaction.atomic():
        user = User.objects.select_for_update().filter(pk=request.mobile_user.pk, is_active=True).first()
        if user is None:
            return failure('请重新登录。', 401)
        identity = LoginIdentity.objects.filter(user=user, provider=provider).first()
        if identity is None:
            return JsonResponse({'ok': True})
        if not user.has_usable_password() and not LoginIdentity.objects.filter(user=user).exclude(
            provider=provider
        ).exists():
            return failure('请先绑定另一种登录方式，再解绑当前方式。', 409)
        if provider == APPLE:
            try:
                apple_login.revoke(identity.encrypted_refresh_token)
            except apple_login.AppleUnavailable:
                return failure('暂时无法撤销 Apple 授权，请稍后重试。', 503)
        identity.delete()
    return JsonResponse({'ok': True})


@mobile_endpoint({'DELETE'})
def email_unbind(request):
    return _unbind(request, EMAIL)


@mobile_endpoint({'DELETE'})
def apple_unbind(request):
    return _unbind(request, APPLE)


@mobile_endpoint({'DELETE'})
def delete_account(request):
    if request.mobile_user.is_staff or request.mobile_user.is_superuser:
        return failure('管理账号请通过服务器管理流程注销。', 403)
    if not _fresh(request):
        return failure('请先重新验证账号，再注销。', 403)
    if payload(request).get('confirm') != True:
        return failure('请确认注销。')
    with transaction.atomic():
        user = User.objects.select_for_update().filter(pk=request.mobile_user.pk).first()
        if user is None:
            return JsonResponse({'ok': True})
        apple = LoginIdentity.objects.filter(user=user, provider=APPLE).first()
        if apple:
            try:
                apple_login.revoke(apple.encrypted_refresh_token)
            except apple_login.AppleUnavailable:
                return failure('暂时无法撤销 Apple 授权，请重试。', 503)
        user.delete()
    return JsonResponse({'ok': True})
