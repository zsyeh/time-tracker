import datetime
import hashlib
from functools import wraps

from django.core.cache import cache
from django.http import JsonResponse
from django.utils import timezone
from django.views.decorators.csrf import csrf_exempt
from rest_framework import exceptions, status
from rest_framework.authentication import BaseAuthentication

from .models import MobileAuthToken

TOUCH_INTERVAL = datetime.timedelta(hours=6)
SLIDING_TTL = datetime.timedelta(days=90)
IDEMPOTENCY_TTL_SECONDS = 15 * 60


class AccountMismatchConflict(exceptions.APIException):
    status_code = status.HTTP_409_CONFLICT
    default_detail = 'Account changed. Reload before using saved learning state.'
    default_code = 'account_changed'


def extract_bearer_token(request):
    header = request.META.get('HTTP_AUTHORIZATION', '')
    if not header:
        return None
    parts = header.split(None, 1)
    if len(parts) != 2 or parts[0].lower() != 'bearer':
        return None
    token = parts[1].strip()
    if not token or len(token) > 256:
        return ''
    return token


def resolve_mobile_token(raw_token):
    if not raw_token:
        return None
    token = (
        MobileAuthToken.objects.select_related('user')
        .filter(
            token_digest=MobileAuthToken.digest(raw_token),
            is_active=True,
            revoked_at__isnull=True,
        )
        .first()
    )
    if token is None:
        return None
    now = timezone.now()
    if token.expires_at <= now:
        return None
    if not token.user.is_active:
        return None
    if token.last_used_at is None or (now - token.last_used_at) >= TOUCH_INTERVAL:
        new_expiry = max(token.expires_at, now + SLIDING_TTL)
        MobileAuthToken.objects.filter(pk=token.pk).update(
            last_used_at=now,
            expires_at=new_expiry,
        )
        token.last_used_at = now
        token.expires_at = new_expiry
    return token


def _check_account_affinity(request, user):
    expected = request.headers.get('X-Learning-User-ID')
    if (
        expected
        and request.path.startswith('/api/')
        and request.path != '/api/auth/session/'
        and expected != str(user.pk)
    ):
        raise AccountMismatchConflict()


class MobileTokenAuthentication(BaseAuthentication):
    """Bearer token authentication for native iOS/iPadOS clients.

    Leaves cookie/CSRF browser SessionAuthentication completely untouched when
    no Authorization Bearer header is sent.
    """

    keyword = 'Bearer'

    def authenticate(self, request):
        raw_token = extract_bearer_token(request)
        if raw_token is None:
            return None
        token = resolve_mobile_token(raw_token)
        if token is None:
            raise exceptions.AuthenticationFailed('Invalid or expired mobile token.')
        _check_account_affinity(request, token.user)
        return (token.user, token)

    def authenticate_header(self, request):
        return self.keyword


def bearer_or_session_view(view_func):
    """Allow plain Django API views to accept Bearer tokens without breaking browser sessions."""

    @csrf_exempt
    @wraps(view_func)
    def wrapped(request, *args, **kwargs):
        raw_token = extract_bearer_token(request)
        if raw_token is not None:
            token = resolve_mobile_token(raw_token)
            if token is None:
                return JsonResponse(
                    {'detail': 'Invalid or expired mobile token.'},
                    status=401,
                    headers={'Cache-Control': 'private, no-store'},
                )
            try:
                _check_account_affinity(request, token.user)
            except AccountMismatchConflict as exc:
                return JsonResponse(
                    {'detail': str(exc.detail)},
                    status=409,
                    headers={'Cache-Control': 'private, no-store'},
                )
            request.user = token.user
            request.auth = token
            return view_func(request, *args, **kwargs)
        # Re-enforce Django CSRF and session auth for non-Bearer browser requests.
        from django.middleware.csrf import CsrfViewMiddleware

        csrf_reason = CsrfViewMiddleware(lambda req: None).process_view(request, view_func, args, kwargs)
        if csrf_reason is not None:
            return csrf_reason
        if not request.user.is_authenticated:
            from django.contrib.auth.views import redirect_to_login

            return redirect_to_login(request.get_full_path())
        return view_func(request, *args, **kwargs)

    return wrapped


def _idempotency_cache_key(request, scope):
    raw_key = (request.headers.get('Idempotency-Key') or '').strip()
    if not raw_key or len(raw_key) > 128 or not getattr(request.user, 'is_authenticated', False):
        return None
    digest = hashlib.sha256(f'{request.user.pk}:{scope}:{raw_key}'.encode('utf-8')).hexdigest()
    return f'mobile-idem-v1:{digest}'


def idempotency_lookup(request, scope):
    cache_key = _idempotency_cache_key(request, scope)
    if not cache_key:
        return None
    cached = cache.get(cache_key)
    if isinstance(cached, dict) and 'status' in cached and 'data' in cached:
        return cached
    return None


def idempotency_store(request, scope, status_code, data):
    cache_key = _idempotency_cache_key(request, scope)
    if not cache_key:
        return
    cache.set(cache_key, {'status': int(status_code), 'data': data}, timeout=IDEMPOTENCY_TTL_SECONDS)
