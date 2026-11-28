from .user_preferences import preferences_snapshot
import csv
import datetime
import json
import re
import secrets
from io import StringIO

from django.contrib.auth import logout
from django.core.cache import cache
from django.db import IntegrityError, transaction
from django.db.models import Count, Exists, OuterRef, Prefetch, Q, TextField, Value
from django.db.models.deletion import ProtectedError
from django.db.models.functions import Replace, Trim, TruncDate
from django.http import Http404, HttpResponse
from django.middleware.csrf import get_token
from django.shortcuts import get_object_or_404
from django.utils import timezone
from django.utils.dateparse import parse_date
from django.views.decorators.csrf import ensure_csrf_cookie
from rest_framework import generics, permissions, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response
from rest_framework.views import APIView

from .analytics import build_dashboard_overview
from .data_encryption import (
    DataEncryptionError,
    encryption_status,
    set_user_encryption,
    user_encryption_enabled,
)
from .learning_log import dispatch_github_note_sync
from .loadtest import is_loadtest_user
from .models import (
    InviteCode, KnowledgePoint, LaunchToken, LearningIssue, SessionReview,
    SessionShare, SiteConfiguration, StudyTag, TaskPreset, TimeLog,
)
from .runtime_settings import runtime_config, save_runtime_config
from .serializers import (
    FinishSessionSerializer,
    InviteCodeCreateSerializer,
    InviteCodeSerializer,
    KnowledgePointSerializer,
    LaunchTokenCreateSerializer,
    LaunchTokenConfigureSerializer,
    LaunchTokenSerializer,
    LearningIssueSerializer,
    PublicSharedSessionSerializer,
    RuntimeSettingsSerializer,
    SessionShareCreateSerializer,
    StartSessionSerializer,
    StudySessionSerializer,
    StudySessionArticleSummarySerializer,
    StudySessionSummarySerializer,
    StudyTagSerializer,
    TaskPresetReadSerializer,
    TaskPresetWriteSerializer,
    UserDataEncryptionSerializer,
)
from .services import (
    MAXIMUM_SESSION_HOURS,
    session_limits,
    MINIMUM_SESSION_MINUTES,
    ActiveSessionConflict,
    abandon_session,
    finish_session,
    normalize_subject,
    start_session,
)


def _local(value):
    return timezone.localtime(value) if timezone.is_aware(value) else value


_PRIVATE_SESSION_SEARCH_FIELDS = ('title', 'details', 'chapter', 'topic', 'breakthrough',
                                  'problems', 'next_action', 'task_path')


def _private_session_candidates(queryset, plan, user):
    from django.db import connection
    from drill.search.private import PrivateTextCandidate
    if not plan.groups:
        return queryset.none()
    if connection.vendor != 'postgresql' or user_encryption_enabled(user.pk):
        return queryset
    from copy import copy
    # The final matcher allows different concepts in title/body/different tags.
    # Preserve that union *per concept*, then intersect concepts.
    for index, group in enumerate(plan.groups):
        group_plan = copy(plan)
        group_plan.groups = [group]
        tags = StudyTag.objects.filter(user=user, sessions__pk=OuterRef('pk')).alias(
            _candidate=PrivateTextCandidate(group_plan, ('name',))).filter(
                Q(_candidate=True) | ~Q(encrypted_content=''))
        text_alias = f'_private_text_candidate_{index}'
        tag_alias = f'_private_tag_candidate_{index}'
        queryset = queryset.alias(**{
            text_alias: PrivateTextCandidate(group_plan, _PRIVATE_SESSION_SEARCH_FIELDS),
            tag_alias: Exists(tags),
        }).filter(Q(**{text_alias: True}) | Q(**{tag_alias: True})
                 | ~Q(encrypted_summary='') | ~Q(encrypted_content=''))
    return queryset


def _private_issue_candidates(queryset, plan, user):
    from django.db import connection
    from drill.search.private import PrivateTextCandidate
    if not plan.groups:
        return queryset.none()
    if connection.vendor != 'postgresql' or user_encryption_enabled(user.pk):
        return queryset
    return queryset.alias(_private_text_candidate=PrivateTextCandidate(plan, ('topic', 'description', 'solution'))).filter(
        Q(_private_text_candidate=True) | ~Q(encrypted_content=''))


def _private_matching_ids(queryset, plan, user, fields, *, limit=None):
    """Stream owner-only values and decrypt through the existing envelope API.

    Full model hydration is reserved for returned rows. Everything here, including
    decrypted tag names, lives only for this request; no plaintext index/cache/log.
    """
    from drill.search.query import private_matches
    from .data_encryption import decrypt_payload, is_encrypted_payload
    model = queryset.model
    queryset = queryset.filter(user=user)
    payload_fields = tuple(model.encrypted_field_groups)
    tags_by_session = {}
    if model is TimeLog:
        tags = {tag.pk: tag.name for tag in StudyTag.objects.filter(user=user).only('pk', 'user', 'name', 'encrypted_content')}
        if tags:
            links = TimeLog.tags.through.objects.filter(timelog__user=user, studytag_id__in=tags).values_list('timelog_id', 'studytag_id')
            for session_id, tag_id in links.iterator(chunk_size=1000):
                tags_by_session.setdefault(session_id, []).append(tags[tag_id])
    columns = ('pk', *fields, *payload_fields)
    matched = []
    for values in queryset.prefetch_related(None).values_list(*columns).iterator(chunk_size=1000):
        row = dict(zip(columns, values))
        for payload_field in payload_fields:
            if is_encrypted_payload(row[payload_field]):
                decoded = decrypt_payload(row[payload_field], user_id=user.pk,
                                          context=f'{model._meta.label_lower}:{payload_field}')
                # Match the mixin's protected field boundary, not arbitrary keys.
                for field in model.encrypted_field_groups[payload_field]:
                    if field in fields and field in decoded:
                        row[field] = decoded[field]
        if private_matches(plan, *(row[field] for field in fields), *tags_by_session.get(row['pk'], ())):
            matched.append(row['pk'])
            if limit is not None and len(matched) >= limit:
                break
    return matched


def _filtered_sessions(request):
    queryset = TimeLog.objects.filter(user=request.user).prefetch_related(Prefetch('tags', queryset=StudyTag.objects.filter(user=request.user)))
    subject = request.query_params.get('subject')
    if subject:
        try:
            queryset = queryset.filter(category=normalize_subject(subject))
        except ValueError:
            return queryset.none()
    status_value = request.query_params.get('status')
    if status_value:
        queryset = queryset.filter(status=status_value)
    tag_id = request.query_params.get('tag')
    if tag_id:
        try:
            queryset = queryset.filter(tags__id=int(tag_id), tags__user=request.user)
        except (TypeError, ValueError):
            return queryset.none()
    date_from = parse_date(request.query_params.get('date_from', ''))
    date_to = parse_date(request.query_params.get('date_to', ''))
    if date_from:
        queryset = queryset.filter(start_time__date__gte=date_from)
    if date_to:
        queryset = queryset.filter(start_time__date__lte=date_to)
    search = request.query_params.get('search', '').strip()
    if search:
        from drill.search.service import get_plan
        from drill.search.query import private_matches
        plan = get_plan(search)
        # No lossy icontains prefilter: Unicode and aliases must inspect the complete
        # owner/date/status scope. Model fields preserve existing at-rest decryption.
        candidates = _private_session_candidates(queryset, plan, request.user)
        matched_ids = _private_matching_ids(candidates, plan, request.user, _PRIVATE_SESSION_SEARCH_FIELDS)
        queryset = queryset.filter(pk__in=matched_ids)
    if request.query_params.get('has_details') == '1':
        if user_encryption_enabled(request.user.pk):
            # Encrypted rows cannot be filtered by plaintext at the database
            # layer. This slower path is limited to users who opt into at-rest
            # encryption; the normal archive query remains database-native.
            article_ids = [
                session.pk
                for session in queryset.iterator(chunk_size=200)
                if str(session.details or '').strip()
            ]
            queryset = queryset.filter(pk__in=article_ids)
        else:
            details_without_layout_whitespace = Replace(
                Replace(
                    Replace('details', Value('\n'), Value(''), output_field=TextField()),
                    Value('\r'), Value(''), output_field=TextField(),
                ),
                Value('\t'), Value(''), output_field=TextField(),
            )
            queryset = queryset.annotate(
                _details_trim=Trim(details_without_layout_whitespace),
            ).exclude(_details_trim='')
    return queryset.order_by('-start_time')


@api_view(['GET'])
@ensure_csrf_cookie
def auth_session(request):
    return Response({
        'authenticated': request.user.is_authenticated,
        'user': {
            'id': request.user.pk,
            'username': request.user.get_username(),
            'is_staff': request.user.is_staff,
            'is_superuser': request.user.is_superuser,
        } if request.user.is_authenticated else None,
        'preferences': preferences_snapshot(request.user) if request.user.is_authenticated else None,
        'csrf_token': get_token(request),
    }, headers={'Cache-Control': 'private, no-store', 'Vary': 'Cookie'})


@api_view(['POST'])
def auth_logout(request):
    logout(request)
    response = Response(status=status.HTTP_204_NO_CONTENT)
    for name in ('learning_ui_visual_v1', 'learning_os_color_scheme', 'learning_os_ui_language'):
        response.delete_cookie(name, path='/')
        if request.get_host().split(':')[0] == 'ehzsy.site' or request.get_host().split(':')[0].endswith('.ehzsy.site'):
            response.delete_cookie(name, path='/', domain='.ehzsy.site')
    return response


class SessionListCreateView(APIView):
    def get(self, request):
        paginator = PageNumberPagination()
        queryset = _filtered_sessions(request)
        # Long Markdown belongs to the resource detail response. `full=1`
        # remains available for compatibility with clients that explicitly need
        # the historical list payload.
        if request.query_params.get('full') == '1':
            serializer_class = StudySessionSerializer
        elif request.query_params.get('articles') == '1':
            serializer_class = StudySessionArticleSummarySerializer
        else:
            serializer_class = StudySessionSummarySerializer
        if serializer_class is StudySessionSummarySerializer:
            queryset = queryset.defer(
                'encrypted_content', 'details', 'breakthrough', 'problems',
                'next_action', 'learning_mode', 'difficulty', 'energy_level',
                'focus_level', 'confidence_before', 'confidence_after',
            )
        page = paginator.paginate_queryset(queryset, request)
        return paginator.get_paginated_response(serializer_class(page, many=True).data)

    def post(self, request):
        serializer = StartSessionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        values = serializer.validated_data
        preset_id = values.pop('task_preset', None)
        preset = None
        if preset_id is not None:
            preset = get_object_or_404(
                TaskPreset.objects.prefetch_related('tags'),
                pk=preset_id,
                user=request.user,
                is_active=True,
            )
            supplied_subject = values.pop('subject', None)
            if supplied_subject and normalize_subject(supplied_subject) != preset.subject:
                return Response(
                    {'detail': 'The task preset does not belong to that subject.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            subject = preset.subject
            values.update({
                'task_preset': preset,
                'task_path': preset.path_label,
                'topic': values.get('topic') or preset.name,
            })
        else:
            subject = values.pop('subject')
        try:
            session, reused = start_session(request.user, subject, **values)
        except ActiveSessionConflict as exc:
            return Response(
                {
                    'detail': 'Another subject is active. Finish or discard it first.',
                    'active_session': StudySessionSerializer(exc.session).data,
                },
                status=status.HTTP_409_CONFLICT,
            )
        return Response(
            {'reused': reused, 'session': StudySessionSerializer(session).data},
            status=status.HTTP_200_OK if reused else status.HTTP_201_CREATED,
        )


class SessionDetailView(generics.RetrieveUpdateAPIView):
    serializer_class = StudySessionSerializer

    def get_queryset(self):
        return TimeLog.objects.filter(user=self.request.user)


class SessionUuidDetailView(SessionDetailView):
    lookup_field = 'uuid'
    lookup_url_kwarg = 'session_uuid'


class SessionFinishView(APIView):
    def post(self, request, pk):
        session = get_object_or_404(TimeLog, pk=pk, user=request.user)
        serializer = FinishSessionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        values = dict(serializer.validated_data)
        if 'tag_ids' in values:
            tag_ids = list(dict.fromkeys(values.pop('tag_ids')))
            tags = list(StudyTag.objects.filter(user=request.user, pk__in=tag_ids))
            if len(tags) != len(tag_ids):
                return Response(
                    {'detail': 'One or more tags were not found.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            values['tags'] = tags
        try:
            session, changed, discard_reason = finish_session(session, values)
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)
        if discard_reason:
            return Response({
                'changed': changed,
                'discarded': True,
                'discard_reason': discard_reason,
                **session_limits(request.user),
                'session': None,
            })
        github_note = (
            dispatch_github_note_sync(session.pk)
            if changed and not is_loadtest_user(request.user)
            else {'status': 'unchanged' if not changed else 'loadtest-skipped'}
        )
        return Response({
            'changed': changed,
            'discarded': False,
            'discard_reason': None,
            **session_limits(request.user),
            'session': StudySessionSerializer(session).data,
            'github_note': github_note,
        })


class SessionPauseView(APIView):
    @transaction.atomic
    def post(self, request, pk):
        from .sprint_goals import sprint_enabled
        if not sprint_enabled(request.user):
            return Response({'detail':'Pause is available in sprint mode.'},status=400)
        action = request.data.get('action')
        if action not in ('pause','resume'):
            return Response({'detail':'action must be pause or resume'},status=400)
        session = get_object_or_404(TimeLog.objects.select_for_update(),pk=pk,user=request.user,status='running')
        intervals = [dict(p) for p in session.pause_intervals]
        now = timezone.now().isoformat()
        if action == 'pause' and not session.is_paused:
            intervals.append({'start':now,'end':None})
        elif action == 'resume' and session.is_paused:
            intervals[-1]['end'] = now
        if intervals != session.pause_intervals:
            session.pause_intervals = intervals
            session.save(update_fields=['pause_intervals','updated_at'])
        return Response(StudySessionSerializer(session).data)


class SessionAbandonView(APIView):
    def post(self, request, pk):
        session = get_object_or_404(TimeLog, pk=pk, user=request.user)
        deleted = abandon_session(session)
        return Response({'deleted': deleted})


class SessionReviewView(APIView):
    """Record a deduplicated review visit and return its per-session trend."""

    window_days = 90

    def _payload(self, session, created=False):
        boundary = timezone.now() - datetime.timedelta(days=self.window_days - 1)
        daily = list(
            SessionReview.objects.filter(session=session, reviewed_at__gte=boundary)
            .annotate(date=TruncDate('reviewed_at'))
            .values('date')
            .annotate(count=Count('id'))
            .order_by('date')
        )
        return {
            'session_id': session.pk,
            'session_uuid': str(session.uuid),
            'total': session.review_count,
            'last_reviewed_at': session.last_reviewed_at,
            'review_days': len(daily),
            'window_days': self.window_days,
            'created': created,
            'daily': [
                {'date': item['date'].isoformat(), 'count': item['count']}
                for item in daily
            ],
        }

    def _session(self, request, *, pk=None, session_uuid=None, lock=False):
        queryset = TimeLog.objects.select_for_update() if lock else TimeLog.objects.all()
        lookup = {'uuid': session_uuid} if session_uuid is not None else {'pk': pk}
        return get_object_or_404(queryset, user=request.user, **lookup)

    def get(self, request, pk=None, session_uuid=None):
        session = self._session(request, pk=pk, session_uuid=session_uuid)
        return Response(self._payload(session))

    def post(self, request, pk=None, session_uuid=None):
        with transaction.atomic():
            session = self._session(
                request, pk=pk, session_uuid=session_uuid, lock=True,
            )
            if session.status != 'completed':
                return Response(
                    {'detail': 'Only completed sessions can be reviewed.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            now = timezone.now()
            cutoff = now - datetime.timedelta(minutes=10)
            recent = SessionReview.objects.filter(
                session=session, user=request.user, reviewed_at__gte=cutoff,
            ).exists()
            created = not recent
            if created:
                SessionReview.objects.create(session=session, user=request.user, reviewed_at=now)
                session.review_count += 1
                session.last_reviewed_at = now
                session.save(update_fields=('review_count', 'last_reviewed_at', 'updated_at'))
        return Response(self._payload(session, created=created))


def _share_payload(share):
    if share is None:
        return {
            'status': 'private',
            'is_shared': False,
            'is_active': False,
            'created_at': None,
            'expires_at': None,
            'revoked_at': None,
        }
    if share.usable:
        share_status = 'active'
    elif share.revoked_at is not None or not share.is_active:
        share_status = 'revoked'
    else:
        share_status = 'expired'
    return {
        'status': share_status,
        'is_shared': True,
        'is_active': share.usable,
        'created_at': share.created_at,
        'expires_at': share.expires_at,
        'revoked_at': share.revoked_at,
    }


class SessionShareView(APIView):
    """Manage one active, hashed public capability for an owned session."""

    def _session(self, request, *, lock=False, session_uuid=None):
        queryset = TimeLog.objects.select_for_update() if lock else TimeLog.objects.all()
        return get_object_or_404(queryset, user=request.user, uuid=session_uuid)

    def get(self, request, session_uuid):
        session = self._session(request, session_uuid=session_uuid)
        share = session.shares.order_by('-created_at').first()
        return Response(_share_payload(share))

    def post(self, request, session_uuid):
        serializer = SessionShareCreateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        with transaction.atomic():
            session = self._session(request, lock=True, session_uuid=session_uuid)
            if session.status != 'completed':
                return Response(
                    {'detail': 'Only completed sessions can be shared.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            existing = session.shares.filter(is_active=True).first()
            if existing and existing.usable:
                return Response(
                    {'detail': 'This session already has an active share. Revoke it before creating another.'},
                    status=status.HTTP_409_CONFLICT,
                )
            if existing:
                existing.revoke()
            share, raw_token = SessionShare.issue(
                session=session,
                expires_at=serializer.validated_data.get('expires_at'),
            )
        from django.conf import settings as django_settings

        payload = _share_payload(share)
        external_host = request.META.get('HTTP_X_TIME_TRACKER_EXTERNAL_HOST', '')
        host_name = (request.get_host().partition(':')[0] or '').lower()
        is_local_test = host_name in {'testserver', 'localhost', '127.0.0.1'}
        if (
            external_host in {'47.95.10.128', 'timer.47-95-10-128.sslip.io'}
            or host_name in {'47.95.10.128', 'timer.47-95-10-128.sslip.io'}
            or (request.META.get('HTTP_AUTHORIZATION', '').lower().startswith('bearer ') and not is_local_test)
        ):
            payload['share_url'] = f'{django_settings.DRILL_AUTH_ORIGIN.rstrip("/")}/share/{raw_token}'
        else:
            payload['share_url'] = request.build_absolute_uri(f'/share/{raw_token}')
        payload['warning'] = 'This URL is shown once because only its hash is stored.'
        return Response(payload, status=status.HTTP_201_CREATED)

    def delete(self, request, session_uuid):
        with transaction.atomic():
            session = self._session(request, lock=True, session_uuid=session_uuid)
            share = session.shares.filter(is_active=True).first()
            if share is None:
                return Response(_share_payload(session.shares.order_by('-created_at').first()))
            share.revoke()
        return Response(_share_payload(share))


class PublicSessionShareView(APIView):
    """Anonymous, read-only, minimal projection of a valid share capability."""

    authentication_classes = []
    permission_classes = [permissions.AllowAny]

    def finalize_response(self, request, response, *args, **kwargs):
        response = super().finalize_response(request, response, *args, **kwargs)
        # Apply capability protections to success and error responses alike so
        # an expired/revoked token is never cached by a browser or intermediary.
        response['Cache-Control'] = 'no-store, max-age=0'
        response['X-Robots-Tag'] = 'noindex, nofollow, noarchive'
        response['Referrer-Policy'] = 'no-referrer'
        return response

    def get(self, request, raw_token):
        if len(raw_token) > 128:
            raise Http404
        share = get_object_or_404(
            SessionShare.objects.select_related('session'),
            token_digest=SessionShare.digest(raw_token),
            is_active=True,
            revoked_at__isnull=True,
            session__status='completed',
        )
        if not share.usable:
            raise Http404
        return Response(PublicSharedSessionSerializer(share.session).data)


class DashboardOverviewView(APIView):
    def get(self, request):
        try:
            days = int(request.query_params.get('days', 180))
        except ValueError:
            return Response({'detail': 'days must be an integer'}, status=400)
        days = max(7, min(days, 366))
        version = cache.get(f'dashboard-version:{request.user.pk}', 1)
        config = runtime_config(user=request.user)
        math_visualization_enabled = SiteConfiguration.math_visualization_is_enabled()
        # Keep a payload schema version in the key so a zero-downtime frontend
        # deployment never receives an older cached response shape.
        cache_key = f'dashboard-overview:v10:{request.user.pk}:{days}:{version}:{config["fingerprint"]}:{int(math_visualization_enabled)}'
        payload = cache.get(cache_key)
        cache_outcome = 'hit' if payload is not None else 'miss'
        if payload is None:
            payload = build_dashboard_overview(request.user, days, config=config['values'])
            payload['features'] = {
                'math_visualization': math_visualization_enabled,
            }
            cache.set(cache_key, payload, timeout=60)
        from .sprint_goals import build_sprint_progress, goal_config, sprint_available
        payload['sprint_available'] = sprint_available(request.user)
        plan = goal_config(request.user)
        payload = dict(payload)
        payload['sprint_progress'] = build_sprint_progress(request.user,config=plan)
        if payload['sprint_progress']:
            payload['daily_target'] = {'minutes':681,'hours':11.35}
            payload['subject_targets'] = {row['subject']:{'minutes':row['target_minutes'],'hours':row['target_minutes']/60} for row in payload['sprint_progress']['today']['subjects']}
        response = Response(payload)
        if hasattr(request, 'loadtest_capability'):
            response['X-Load-Test-Cache'] = cache_outcome
        return response


class RuntimeSettingsView(APIView):
    """Read and atomically persist the allow-listed local instance settings."""

    def get(self, request):
        return Response(runtime_config(user=request.user))

    def put(self, request):
        if not request.user.is_superuser:
            return Response(
                {'detail': 'Only the instance superuser can synchronize local environment settings.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        serializer = RuntimeSettingsSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        values = {
            key: value.isoformat() if hasattr(value, 'isoformat') else value
            for key, value in serializer.validated_data.items()
        }
        try:
            payload = save_runtime_config(values, user=request.user)
        except OSError:
            return Response(
                {'detail': 'The local settings file is not writable.'},
                status=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        return Response(payload)


class UserDataEncryptionView(APIView):
    """Read or change the current user's transparent at-rest storage policy."""

    def get(self, request):
        return Response(encryption_status(request.user))

    def put(self, request):
        serializer = UserDataEncryptionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            payload = set_user_encryption(
                request.user,
                serializer.validated_data['enabled'],
            )
        except DataEncryptionError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_503_SERVICE_UNAVAILABLE)
        return Response(payload)


class InviteCodeListCreateView(APIView):
    def _queryset(self, request):
        queryset = InviteCode.objects.select_related('created_by').prefetch_related(
            'redemptions__user',
        )
        if not request.user.is_staff:
            queryset = queryset.filter(created_by=request.user)
        return queryset

    def get(self, request):
        queryset = self._queryset(request)[:100]
        return Response(InviteCodeSerializer(queryset, many=True).data)

    def post(self, request):
        serializer = InviteCodeCreateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        fields = dict(serializer.validated_data)
        if not request.user.is_staff:
            local_day = timezone.localdate()
            fields.update({
                'max_uses': 1,
                'expires_at': None,
                'is_self_service': True,
                'issued_local_date': local_day,
            })
            if InviteCode.objects.filter(
                created_by=request.user,
                is_self_service=True,
                issued_local_date=local_day,
            ).exists():
                return Response(
                    {'detail': 'Your one-time invite for today has already been generated.'},
                    status=status.HTTP_409_CONFLICT,
                )
        try:
            with transaction.atomic():
                invite, raw_code = InviteCode.issue(
                    created_by=request.user,
                    **fields,
                )
        except IntegrityError:
            return Response(
                {'detail': 'Your one-time invite for today has already been generated.'},
                status=status.HTTP_409_CONFLICT,
            )
        payload = InviteCodeSerializer(invite).data
        payload.update({
            'raw_code': raw_code,
            'signup_url': request.build_absolute_uri('/accounts/signup/'),
        })
        return Response(payload, status=status.HTTP_201_CREATED)


class InviteCodeActionView(APIView):
    def post(self, request, pk, action):
        queryset = InviteCode.objects.all()
        if not request.user.is_staff:
            queryset = queryset.filter(created_by=request.user)
        invite = get_object_or_404(queryset, pk=pk)
        if action != 'revoke':
            return Response({'detail': 'Unsupported action.'}, status=status.HTTP_400_BAD_REQUEST)
        invite.is_active = False
        invite.save(update_fields=('is_active',))
        return Response(InviteCodeSerializer(invite).data)


def _search_snippet(query, *values, length=180):
    text = next(
        (str(value) for value in values if value and query.casefold() in str(value).casefold()),
        next((str(value) for value in values if value), ''),
    )
    text = re.sub(r'\s+', ' ', text).strip()
    if len(text) <= length:
        return text
    match_at = text.casefold().find(query.casefold())
    start = max(0, match_at - 55) if match_at >= 0 else 0
    start = min(start, max(0, len(text) - length))
    excerpt = text[start:start + length].strip()
    return f"{'…' if start else ''}{excerpt}{'…' if start + length < len(text) else ''}"


class GlobalSearchView(APIView):
    """Return bounded cross-feature search summaries without full session bodies."""

    def get(self, request):
        query = request.query_params.get('q', '').strip()
        if not query:
            return Response({'query': '', 'results': []})
        try:
            limit = int(request.query_params.get('limit', 16))
        except ValueError:
            return Response({'detail': 'limit must be an integer'}, status=400)
        limit = max(1, min(limit, 24))

        from drill.search.service import get_plan
        from drill.search.query import private_matches
        plan = get_plan(query)
        session_queryset = TimeLog.objects.filter(user=request.user, status='completed').prefetch_related(Prefetch('tags', queryset=StudyTag.objects.filter(user=request.user))).order_by('-start_time', '-pk')
        session_queryset = _private_session_candidates(session_queryset, plan, request.user)
        session_ids = _private_matching_ids(session_queryset, plan, request.user,
                                            _PRIVATE_SESSION_SEARCH_FIELDS, limit=limit)
        sessions = session_queryset.filter(pk__in=session_ids)
        issue_queryset = _private_issue_candidates(LearningIssue.objects.filter(user=request.user), plan, request.user).order_by('-updated_at', '-pk')
        issue_ids = _private_matching_ids(issue_queryset, plan, request.user,
                                          ('topic', 'description', 'solution'), limit=limit)
        issues = issue_queryset.filter(pk__in=issue_ids)

        results = []
        for session in sessions:
            results.append({
                'kind': 'session',
                'record_id': session.pk,
                'session_uuid': str(session.uuid),
                'title': session.title or session.topic or session.chapter or 'Untitled session',
                'snippet': _search_snippet(
                    query, session.title, session.details, session.topic, session.chapter,
                    session.task_path, *(tag.name for tag in session.tags.all()),
                    session.breakthrough, session.problems, session.next_action,
                ),
                'subject': session.category,
                'subject_label': session.get_category_display(),
                'occurred_at': _local(session.start_time).isoformat(),
                '_sort': session.start_time,
            })
        for issue in issues:
            results.append({
                'kind': 'issue',
                'record_id': issue.pk,
                'title': issue.topic or issue.get_issue_type_display(),
                'snippet': _search_snippet(query, issue.topic, issue.description, issue.solution),
                'subject': issue.category,
                'subject_label': issue.get_category_display(),
                'occurred_at': _local(issue.updated_at).isoformat(),
                '_sort': issue.updated_at,
            })
        results.sort(key=lambda item: item['_sort'], reverse=True)
        for item in results:
            item.pop('_sort', None)
        return Response({'query': query, 'results': results[:limit]})


class LearningIssueListCreateView(generics.ListCreateAPIView):
    serializer_class = LearningIssueSerializer

    def get_queryset(self):
        return LearningIssue.objects.filter(user=self.request.user).select_related('study_session')

    def create(self, request, *args, **kwargs):
        from .mobile_auth import idempotency_lookup, idempotency_store

        cached = idempotency_lookup(request, 'tracker-issue')
        if cached is not None:
            return Response(cached['data'], status=cached['status'])
        response = super().create(request, *args, **kwargs)
        if response.status_code == status.HTTP_201_CREATED:
            idempotency_store(request, 'tracker-issue', response.status_code, response.data)
        return response

    def perform_create(self, serializer):
        serializer.save(user=self.request.user)


class LearningIssueDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = LearningIssueSerializer

    def get_queryset(self):
        return LearningIssue.objects.filter(user=self.request.user)


class StudyTagListCreateView(APIView):
    def get(self, request):
        tags = StudyTag.objects.filter(user=request.user)
        return Response(StudyTagSerializer(tags, many=True).data)

    def post(self, request):
        serializer = StudyTagSerializer(data=request.data, context={'request': request})
        serializer.is_valid(raise_exception=True)
        tag = serializer.save(user=request.user)
        cache.set(f'dashboard-version:{request.user.pk}', timezone.now().timestamp(), timeout=None)
        return Response(StudyTagSerializer(tag).data, status=status.HTTP_201_CREATED)


class StudyTagDetailView(APIView):
    def patch(self, request, pk):
        tag = get_object_or_404(StudyTag, user=request.user, pk=pk)
        serializer = StudyTagSerializer(
            tag,
            data=request.data,
            partial=True,
            context={'request': request},
        )
        serializer.is_valid(raise_exception=True)
        serializer.save()
        cache.set(f'dashboard-version:{request.user.pk}', timezone.now().timestamp(), timeout=None)
        return Response(serializer.data)

    def delete(self, request, pk):
        tag = get_object_or_404(StudyTag, user=request.user, pk=pk)
        if tag.sessions.exists() or tag.task_presets.exists():
            return Response(
                {'detail': 'Remove this tag from Sessions and task presets before deleting it.'},
                status=status.HTTP_409_CONFLICT,
            )
        tag.delete()
        cache.set(f'dashboard-version:{request.user.pk}', timezone.now().timestamp(), timeout=None)
        return Response(status=status.HTTP_204_NO_CONTENT)


def _task_preset_queryset(user, *, active_only=False):
    queryset = TaskPreset.objects.filter(user=user)
    if active_only:
        queryset = queryset.filter(is_active=True)
    return queryset.select_related(
        'parent__parent__parent',
    ).prefetch_related('tags')


class TaskPresetListCreateView(APIView):
    def get(self, request):
        presets = _task_preset_queryset(request.user)
        return Response(TaskPresetReadSerializer(presets, many=True).data)

    def post(self, request):
        serializer = TaskPresetWriteSerializer(
            data=request.data,
            context={'request': request},
        )
        serializer.is_valid(raise_exception=True)
        preset = serializer.save()
        cache.set(f'dashboard-version:{request.user.pk}', timezone.now().timestamp(), timeout=None)
        preset = _task_preset_queryset(request.user).get(pk=preset.pk)
        return Response(TaskPresetReadSerializer(preset).data, status=status.HTTP_201_CREATED)


class TaskPresetDetailView(APIView):
    def patch(self, request, pk):
        preset = get_object_or_404(_task_preset_queryset(request.user), pk=pk)
        serializer = TaskPresetWriteSerializer(
            data=request.data,
            partial=True,
            context={'request': request, 'instance': preset},
        )
        serializer.is_valid(raise_exception=True)
        preset = serializer.save()
        cache.set(f'dashboard-version:{request.user.pk}', timezone.now().timestamp(), timeout=None)
        preset = _task_preset_queryset(request.user).get(pk=preset.pk)
        return Response(TaskPresetReadSerializer(preset).data)

    def delete(self, request, pk):
        preset = get_object_or_404(TaskPreset, user=request.user, pk=pk)
        if preset.children.filter(is_active=True).exists():
            return Response(
                {'detail': 'Archive or move child tasks before removing this task.'},
                status=status.HTTP_409_CONFLICT,
            )
        if preset.sessions.exists():
            preset.is_active = False
            preset.is_home_shortcut = False
            preset.save(update_fields=('is_active', 'is_home_shortcut', 'updated_at'))
            cache.set(f'dashboard-version:{request.user.pk}', timezone.now().timestamp(), timeout=None)
            return Response(TaskPresetReadSerializer(preset).data)
        try:
            preset.delete()
        except ProtectedError:
            return Response(
                {'detail': 'Archive or move child tasks before removing this task.'},
                status=status.HTTP_409_CONFLICT,
            )
        cache.set(f'dashboard-version:{request.user.pk}', timezone.now().timestamp(), timeout=None)
        return Response(status=status.HTTP_204_NO_CONTENT)


class CompletionOptionsView(APIView):
    def get(self, request):
        presets = _task_preset_queryset(request.user, active_only=True)
        tags = StudyTag.objects.filter(user=request.user)
        recent_titles = []
        seen = set()
        recent_sessions = TimeLog.objects.filter(
            user=request.user,
            status='completed',
        ).only('title', 'encrypted_summary', 'user_id').order_by('-end_time')[:40]
        for session in recent_sessions:
            title = ' '.join(str(session.title or '').split()).strip()
            key = title.casefold()
            if title and key not in seen:
                recent_titles.append(title)
                seen.add(key)
            if len(recent_titles) >= 8:
                break
        return Response({
            'presets': TaskPresetReadSerializer(presets, many=True).data,
            'tags': StudyTagSerializer(tags, many=True).data,
            'recent_titles': recent_titles,
        })


class KnowledgePointListCreateView(generics.ListCreateAPIView):
    serializer_class = KnowledgePointSerializer
    pagination_class = None

    def get_queryset(self):
        return KnowledgePoint.objects.filter(user=self.request.user).select_related('parent')

    def perform_create(self, serializer):
        serializer.save(user=self.request.user)


class KnowledgePointDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = KnowledgePointSerializer

    def get_queryset(self):
        return KnowledgePoint.objects.filter(user=self.request.user)


class LaunchTokenListCreateView(APIView):
    def get(self, request):
        tokens = LaunchToken.objects.filter(user=request.user)
        return Response(LaunchTokenSerializer(tokens, many=True).data)

    def post(self, request):
        serializer = LaunchTokenCreateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        values = serializer.validated_data
        values['category'] = normalize_subject(values.pop('subject'))
        token, raw_token, disturbance_token = LaunchToken.issue_with_disturbance(
            user=request.user,
            **values,
        )
        data = LaunchTokenSerializer(token).data
        data.update(_launch_uri_payload(request, raw_token, disturbance_token))
        return Response(data, status=status.HTTP_201_CREATED)


def _launch_uri_payload(request, raw_token=None, disturbance_token=None):
    payload = {
        'shortcuts_create_url': 'shortcuts://create-shortcut',
        'warning': 'Capability URLs are displayed once. Save them in Shortcuts now.',
    }
    if raw_token:
        payload.update({
            'raw_token': raw_token,
            'launch_url': request.build_absolute_uri(f'/launch/{raw_token}'),
            'shortcut_start_url': request.build_absolute_uri(
                f'/api/launch/{raw_token}/start',
            ),
        })
    if disturbance_token:
        payload.update({
            'raw_disturbance_token': disturbance_token,
            'disturbance_url': request.build_absolute_uri(
                f'/api/disturbance/{disturbance_token}/record',
            ),
        })
    return payload


class LaunchTokenActionView(APIView):
    def post(self, request, pk, action):
        token = get_object_or_404(LaunchToken, pk=pk, user=request.user)
        if action in {'pause', 'resume'}:
            if not token.is_active:
                return Response(
                    {'detail': 'A revoked token must be regenerated before it can be resumed.'},
                    status=status.HTTP_409_CONFLICT,
                )
            token.is_paused = action == 'pause'
            token.save(update_fields=('is_paused',))
            return Response(LaunchTokenSerializer(token).data)
        if action == 'revoke':
            token.is_active = False
            token.is_paused = False
            token.save(update_fields=('is_active', 'is_paused'))
            return Response(LaunchTokenSerializer(token).data)
        if action == 'regenerate':
            raw_token = secrets.token_urlsafe(32)
            token.token_digest = LaunchToken.digest(raw_token)
            token.is_active = True
            token.is_paused = False
            token.usage_count = 0
            token.last_used_at = None
            token.save(update_fields=(
                'token_digest', 'is_active', 'is_paused', 'usage_count', 'last_used_at',
            ))
            data = LaunchTokenSerializer(token).data
            data.update(_launch_uri_payload(request, raw_token=raw_token))
            data['warning'] = 'The new start URLs are displayed once. Previous start URLs are now invalid.'
            return Response(data)
        if action == 'regenerate-disturbance':
            if not token.is_active:
                return Response(
                    {'detail': 'Regenerate the start URI to reactivate this capability first.'},
                    status=status.HTTP_409_CONFLICT,
                )
            raw_token = secrets.token_urlsafe(32)
            token.disturbance_token_digest = LaunchToken.digest(raw_token)
            token.save(update_fields=('disturbance_token_digest',))
            data = LaunchTokenSerializer(token).data
            data.update(_launch_uri_payload(request, disturbance_token=raw_token))
            data['warning'] = 'The new disturbance URL is displayed once. The previous disturbance URL is now invalid.'
            return Response(data)
        if action == 'delete':
            token.delete()
            return Response(status=status.HTTP_204_NO_CONTENT)
        return Response({'detail': 'unknown action'}, status=status.HTTP_404_NOT_FOUND)

    def put(self, request, pk, action):
        if action != 'configure':
            return Response({'detail': 'unknown action'}, status=status.HTTP_404_NOT_FOUND)
        token = get_object_or_404(LaunchToken, pk=pk, user=request.user)
        serializer = LaunchTokenConfigureSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        for field, value in serializer.validated_data.items():
            setattr(token, field, value)
        token.save(update_fields=tuple(serializer.validated_data))
        return Response(LaunchTokenSerializer(token).data)


def _session_export_rows(request):
    return list(
        _filtered_sessions(request).filter(status='completed').prefetch_related('issues')
    )


@api_view(['GET'])
def export_csv(request):
    output = StringIO()
    writer = csv.writer(output)
    writer.writerow([
        'session_id', 'user_id', 'date', 'start_time', 'end_time', 'duration_minutes',
        'efficiency_grade', 'efficiency_coefficient', 'credited_duration_minutes',
        'subject', 'chapter', 'topic', 'learning_mode', 'difficulty', 'energy_level',
        'focus_level', 'confidence_before', 'confidence_after', 'status', 'title', 'details',
        'task_path', 'tags', 'breakthrough', 'problems', 'next_action', 'disturbance_count',
        'last_disturbance_at', 'issues_json',
    ])
    for session in _session_export_rows(request):
        issues = [
            {
                'type': issue.issue_type,
                'description': issue.description,
                'solution': issue.solution,
                'resolved': issue.resolved,
            }
            for issue in session.issues.all()
        ]
        local_start = _local(session.start_time)
        writer.writerow([
            session.pk, session.user_id, local_start.date().isoformat(), local_start.isoformat(),
            _local(session.end_time).isoformat(), session.duration_minutes,
            session.efficiency_grade, session.efficiency_coefficient,
            session.credited_duration_minutes, session.category,
            session.chapter, session.topic, session.learning_mode, session.difficulty,
            session.energy_level, session.focus_level, session.confidence_before,
            session.confidence_after, session.status, session.title or '', session.details,
            session.task_path, ', '.join(tag.name for tag in session.tags.all()),
            session.breakthrough, session.problems, session.next_action,
            session.disturbance_count,
            _local(session.last_disturbance_at).isoformat() if session.last_disturbance_at else '',
            json.dumps(issues, ensure_ascii=False),
        ])
    response = HttpResponse(output.getvalue(), content_type='text/csv; charset=utf-8')
    response['Content-Disposition'] = 'attachment; filename="learning-sessions.csv"'
    return response


@api_view(['GET'])
def export_json(request):
    data = []
    for session in _session_export_rows(request):
        item = StudySessionSerializer(session).data
        item['user_ref'] = f'user-{session.user_id}'
        item['issues'] = LearningIssueSerializer(session.issues.all(), many=True).data
        data.append(item)
    response = HttpResponse(
        json.dumps({'sessions': data}, ensure_ascii=False, indent=2),
        content_type='application/json; charset=utf-8',
    )
    response['Content-Disposition'] = 'attachment; filename="learning-sessions.json"'
    return response


@api_view(['GET'])
def export_markdown(request):
    lines = ['# Study session export', '']
    current_day = None
    for session in _session_export_rows(request):
        local_start = _local(session.start_time)
        day = local_start.date().isoformat()
        if day != current_day:
            lines.extend([f'## {day}', ''])
            current_day = day
        lines.extend([
            f"### {session.get_category_display()} · {session.credited_duration_minutes} credited minutes",
            '',
            f'- Time: {local_start:%H:%M}–{_local(session.end_time):%H:%M}',
            f'- Actual duration: {session.duration_minutes} minutes',
            (
                f'- Efficiency: {session.efficiency_grade} '
                f'({session.efficiency_coefficient:.2f})'
            ),
            f'- Chapter: {session.chapter or "Not provided"}',
            f'- Topic: {session.topic or "Not provided"}',
            f'- Task: {session.task_path or "Not provided"}',
            f'- Tags: {", ".join(tag.name for tag in session.tags.all()) or "None"}',
            f'- Mode: {session.learning_mode or "Not provided"}',
            f'- Disturbances: {session.disturbance_count}',
            (
                f'- Last disturbance: {_local(session.last_disturbance_at).isoformat()}'
                if session.last_disturbance_at else '- Last disturbance: None'
            ),
            '',
            f'### {session.title or "Untitled session"}',
            '',
            session.details,
            '',
        ])
    response = HttpResponse('\n'.join(lines), content_type='text/markdown; charset=utf-8')
    response['Content-Disposition'] = 'attachment; filename="learning-sessions.md"'
    return response
