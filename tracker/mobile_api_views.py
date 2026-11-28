from urllib.parse import urlencode

from django.conf import settings
from django.contrib.auth import authenticate, get_user_model
from django.contrib.auth.decorators import login_required
from django.core.cache import cache
from django.db import transaction
from django.http import HttpResponseRedirect
from django.shortcuts import get_object_or_404
from django.utils import timezone
from django.views.decorators.cache import never_cache
from rest_framework import permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import MobileAuthHandoff, MobileAuthToken, SiteConfiguration, TimeLog
from .serializers import StudySessionSerializer
from .sprint_goals import sprint_available
from .user_preferences import preferences_snapshot

MOBILE_LOGIN_LIMIT_WINDOW = 15 * 60
MOBILE_LOGIN_MAX_FAILURES = 20
MOBILE_CALLBACK_SCHEME = 'learningos://auth-callback'


class MobileAppRedirect(HttpResponseRedirect):
    allowed_schemes = ['learningos']


def canonical_share_origins():
    return {
        'timer': settings.DRILL_AUTH_ORIGIN.rstrip('/'),
        'drill': settings.DRILL_ORIGIN.rstrip('/'),
        'ei': settings.EI_ORIGIN.rstrip('/'),
    }


def _client_ip(request):
    forwarded = request.META.get('HTTP_X_FORWARDED_FOR', '')
    if forwarded:
        return forwarded.split(',')[0].strip()
    return request.META.get('REMOTE_ADDR', 'unknown')


def _rate_limit_key(ip):
    return f'mobile-login-fail-v1:{ip}'


def _is_rate_limited(ip):
    return (cache.get(_rate_limit_key(ip)) or 0) >= MOBILE_LOGIN_MAX_FAILURES


def _record_login_failure(ip):
    key = _rate_limit_key(ip)
    count = (cache.get(key) or 0) + 1
    cache.set(key, count, timeout=MOBILE_LOGIN_LIMIT_WINDOW)


def _user_payload(user):
    return {
        'id': user.pk,
        'username': user.get_username(),
        'is_staff': user.is_staff,
        'is_superuser': user.is_superuser,
    }


def _token_issue_payload(user, token, raw_token):
    return {
        'token': raw_token,
        'token_id': token.pk,
        'token_prefix': token.token_prefix,
        'device_name': token.device_name,
        'platform': token.platform,
        'expires_at': token.expires_at,
        'user': _user_payload(user),
        'preferences': preferences_snapshot(user),
        'server_time': timezone.now(),
        'share_origins': canonical_share_origins(),
    }


class MobileLoginView(APIView):
    """Username + password login for native iOS/iPadOS apps returning a Bearer token."""

    authentication_classes = []
    permission_classes = [permissions.AllowAny]

    def post(self, request):
        ip = _client_ip(request)
        if _is_rate_limited(ip):
            return Response(
                {'detail': 'Too many failed login attempts. Try again in 15 minutes.'},
                status=status.HTTP_429_TOO_MANY_REQUESTS,
            )

        username = str(request.data.get('username') or '').strip()
        password = str(request.data.get('password') or '')
        device_name = str(request.data.get('device_name') or 'iOS Device').strip()[:120]
        platform = str(request.data.get('platform') or 'ios').strip().lower()

        if not username or not password:
            return Response(
                {'detail': 'Username and password are required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Check inactive account explicitly so error messaging stays accurate.
        User = get_user_model()
        existing = User.objects.filter(username=username).first()
        if existing is not None and not existing.is_active and existing.check_password(password):
            return Response(
                {'detail': 'This account is inactive.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        user = authenticate(request=request, username=username, password=password)
        if user is None or not user.is_active:
            _record_login_failure(ip)
            return Response(
                {'detail': 'Invalid username or password.'},
                status=status.HTTP_401_UNAUTHORIZED,
            )

        token, raw_token = MobileAuthToken.issue(
            user=user,
            device_name=device_name,
            platform=platform,
        )
        return Response(
            _token_issue_payload(user, token, raw_token),
            status=status.HTTP_201_CREATED,
            headers={'Cache-Control': 'private, no-store'},
        )


@never_cache
@login_required
def mobile_web_handoff_start(request):
    """Bridge an authenticated Web/Passkey session back to the native app via a 120s code."""
    if not request.user.is_active:
        return MobileAppRedirect(f'{MOBILE_CALLBACK_SCHEME}?error=inactive')
    device_name = (request.GET.get('device_name') or 'iOS Device').strip()[:120]
    platform = (request.GET.get('platform') or 'ios').strip().lower()
    _handoff, raw_code = MobileAuthHandoff.issue(
        user=request.user,
        device_name=device_name,
        platform=platform,
    )
    query = urlencode({'code': raw_code})
    response = MobileAppRedirect(f'{MOBILE_CALLBACK_SCHEME}?{query}')
    response['Cache-Control'] = 'private, no-store'
    return response


class MobileWebHandoffExchangeView(APIView):
    """Exchange a one-time Passkey/Web handoff code for a long-lived MobileAuthToken."""

    authentication_classes = []
    permission_classes = [permissions.AllowAny]

    def post(self, request):
        raw_code = str(request.data.get('code') or '').strip()
        if not raw_code or len(raw_code) > 256:
            return Response({'detail': 'Invalid handoff code.'}, status=status.HTTP_400_BAD_REQUEST)

        now = timezone.now()
        with transaction.atomic():
            handoff = (
                MobileAuthHandoff.objects.select_for_update()
                .select_related('user')
                .filter(
                    code_digest=MobileAuthHandoff.digest(raw_code),
                    consumed_at__isnull=True,
                )
                .first()
            )
            if handoff is None or handoff.expires_at <= now or not handoff.user.is_active:
                return Response(
                    {'detail': 'Handoff code is invalid or expired.'},
                    status=status.HTTP_401_UNAUTHORIZED,
                )
            handoff.consumed_at = now
            handoff.save(update_fields=['consumed_at'])
            device_name = str(request.data.get('device_name') or handoff.device_name or 'iOS Device').strip()[:120]
            platform = str(request.data.get('platform') or handoff.platform or 'ios').strip().lower()
            token, raw_token = MobileAuthToken.issue(
                user=handoff.user,
                device_name=device_name,
                platform=platform,
            )

        return Response(
            _token_issue_payload(handoff.user, token, raw_token),
            status=status.HTTP_201_CREATED,
            headers={'Cache-Control': 'private, no-store'},
        )


class MobileLogoutView(APIView):
    """Revoke the current mobile Bearer token."""

    def post(self, request):
        if isinstance(request.auth, MobileAuthToken):
            request.auth.revoke()
        return Response(status=status.HTTP_204_NO_CONTENT)


class MobileSessionListView(APIView):
    """List active native mobile device tokens for the authenticated user."""

    def get(self, request):
        now = timezone.now()
        current_id = request.auth.pk if isinstance(request.auth, MobileAuthToken) else None
        tokens = MobileAuthToken.objects.filter(
            user=request.user,
            is_active=True,
            revoked_at__isnull=True,
            expires_at__gt=now,
        ).order_by('-last_used_at', '-created_at')
        results = [
            {
                'id': item.pk,
                'token_prefix': item.token_prefix,
                'device_name': item.device_name,
                'platform': item.platform,
                'created_at': item.created_at,
                'last_used_at': item.last_used_at,
                'expires_at': item.expires_at,
                'is_current': item.pk == current_id,
            }
            for item in tokens
        ]
        return Response({'results': results}, headers={'Cache-Control': 'private, no-store'})


class MobileSessionRevokeView(APIView):
    """Revoke an owned mobile device token by ID."""

    def post(self, request, pk):
        token = get_object_or_404(MobileAuthToken, pk=pk, user=request.user)
        token.revoke()
        return Response({'revoked': True, 'id': token.pk})


class MobileBootstrapView(APIView):
    """Single-round-trip cold-start bootstrap for the native iOS/iPadOS client."""

    def get(self, request):
        active_session = (
            TimeLog.objects.filter(user=request.user, status='running')
            .select_related('task_preset')
            .prefetch_related('tags')
            .order_by('-start_time')
            .first()
        )
        config = SiteConfiguration.objects.first()
        return Response(
            {
                'api_version': 1,
                'server_time': timezone.now(),
                'user': _user_payload(request.user),
                'preferences': preferences_snapshot(request.user),
                'features': {
                    'math_visualization': bool(config.math_visualization_enabled) if config else False,
                },
                'sprint_available': sprint_available(request.user),
                'active_session': StudySessionSerializer(active_session).data if active_session else None,
                'share_origins': canonical_share_origins(),
                'workspaces': ['timer', 'drill', 'ei'],
            },
            headers={'Cache-Control': 'private, no-store'},
        )
