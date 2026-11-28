import datetime
from urllib.parse import parse_qs, urlsplit

from django.conf import settings
from django.core.paginator import EmptyPage, PageNotAnInteger, Paginator
from django.db import transaction
from django.db.models import Case, CharField, Value, When, Avg, Count, Exists, Max, OuterRef, Prefetch, Q, Subquery, Sum
from django.db.models.functions import Coalesce, Length, TruncDate
from django.http import Http404, HttpResponse, HttpResponseNotModified
from django.shortcuts import get_object_or_404
from django.utils import timezone
from django.utils.decorators import method_decorator
from django.views.decorators.gzip import gzip_page
from django.utils.http import parse_etags
from rest_framework import status
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response
from rest_framework.views import APIView

from .cleaning import SOURCE_LABELS
from .exam_types import with_exam_type, filter_exam_type, type_group, queryset_type_statistics
from .selected_collections import CODES as SELECTED_COLLECTIONS, filter_collection
from .models import (
    DrillContentShare, ExamBlueprint, ExamPaper, ExamPaperItem, Question, QuestionAsset,
    QuestionAttempt, QuestionAttemptError, QuestionDocument, QuestionErratum, QuestionMarker,
    QuestionReviewPlan, QuestionTimingSession, QuestionTopic, QuestionRevisionAsset,
    QuestionUserState, TopicMastery,
)
from .cockpit import COURSES, apply_mastery_grade, course_for_title, eligible_topic_questions, syllabus_documents, syllabus_topics
from .ei_syllabus import EXAM_OVERVIEW, course_syllabus_payload, match_official_requirement
from .paper_generator import PaperGenerationError, PaperGenerator
from .paper_pdf import render_paper_pdf
from .diagnostics import (
    attempt_payload, infer_stage, rebuild_review_plan, rebuild_topic_mastery,
    review_plan_payload, update_review_plan,
)
from .sharing import public_share_url
from .notes import MAX_QUESTION_NOTE_LENGTH, merge_note_values
from .serializers import (
    ExamPaperCreateSerializer, ExamPaperItemUpdateSerializer, ExamPaperItemReplaceSerializer,
    ExamPaperStatusSerializer, PaperGenerateSerializer, QuestionAttemptCreateSerializer,
    QuestionMarkerSelectionSerializer, QuestionSummarySerializer, QuestionTimingSerializer,
    QuestionUserStateSerializer,
)


def request_workspace(request):
    headers = getattr(request, 'headers', None)
    path = getattr(request, 'path', '') or ''
    if headers and path.startswith('/api/drill/'):
        header_ws = (headers.get('X-Learning-Workspace') or '').strip().lower()
        if header_ws in ('drill', 'ei'):
            return header_ws
    from .web_views import practice_site
    return practice_site(request) or 'drill'


def workspace_questions(request):
    return with_exam_type(Question.objects.filter(document__workspace=request_workspace(request)))


def question_progress(queryset, user, *, include_latest=True, include_user_state=True):
    queryset = with_exam_type(queryset)
    latest = QuestionAttempt.objects.filter(
        user=user,
        question_id=OuterRef('pk'),
    ).order_by('-created_at', '-pk')
    queryset = queryset.annotate(
        attempt_count=Count(
            'attempts',
            filter=Q(attempts__user=user, attempts__result__in=('done', 'correct', 'review')),
        ),
        state_change_count=Count('attempts', filter=Q(attempts__user=user)),
    )
    if include_user_state:
        user_state = QuestionUserState.objects.filter(user=user, question_id=OuterRef('pk'))
        queryset = queryset.annotate(
            is_favorite=Exists(user_state.filter(is_favorite=True)),
            review_later=Exists(user_state.filter(review_later=True)),
            saved_note=Subquery(user_state.values('note')[:1]),
        )
    if include_latest:
        queryset = queryset.annotate(
            latest_result=Subquery(latest.values('result')[:1]),
            latest_attempted_at=Subquery(latest.values('created_at')[:1]),
        )
    return queryset


def summary_payload(question):
    return QuestionSummarySerializer(question).data


def paper_queryset(user):
    revision_assets = QuestionRevisionAsset.objects.select_related('asset').only(
        'revision_id', 'position', 'asset_type', 'asset__id', 'asset__width',
        'asset__height', 'asset__mime_type', 'asset__sha256',
    )
    return ExamPaper.objects.filter(user=user).select_related('blueprint').prefetch_related(
        Prefetch(
            'items',
            queryset=ExamPaperItem.objects.select_related(
                'section', 'question', 'question_revision',
            ).prefetch_related(Prefetch(
                'question_revision__revision_assets', queryset=revision_assets,
            )).order_by('position'),
        ),
    )


def paper_item_payload(item, *, review, latest_result=None, image_only=False, user_state=None, answers_allowed=True):
    question = item.question
    revision = item.question_revision
    revision_assets = list(revision.revision_assets.all())
    question_assets = [
        {
            'id': link.asset.pk,
            'url': f'/api/drill/assets/{link.asset.pk}/?v={link.asset.sha256[:16]}',
            'width': link.asset.width,
            'height': link.asset.height,
            'position': link.position,
        }
        for link in revision_assets if link.asset_type == 'question_crop'
    ]
    payload = {
        'id': item.pk,
        'position': item.position,
        'score': float(item.score),
        'user_answer': item.user_answer,
        'self_score': float(item.self_score) if item.self_score is not None else None,
        'self_note': item.self_note,
        'result': item.result,
        'time_spent_seconds': item.time_spent_seconds,
        'question': {
            'is_favorite': bool((user_state or {}).get('is_favorite', False)),
            'state_version': (user_state or {}).get('version', 1),
            'uuid': str(question.uuid),
            'revision_uuid': str(revision.uuid),
            'revision_number': revision.number,
            # Paper position is the readable, stable title. Imported source labels
            # often contain OCR fragments and can span several lines.
            'display_label': f'Question {item.position:02d}',
            'source_label': revision.source_label,
            'document': revision.document_title,
            'topic': revision.topic_title,
            'question_type': item.section.question_type if image_only else revision.question_type,
            # Cropped source images are authoritative in papers. Do not duplicate
            # noisy OCR beside them; text remains available for image-less records.
            'prompt_text': '' if question_assets else revision.prompt_text,
            'latex_text': '' if question_assets else revision.latex_text,
            'content_mode': revision.content_mode,
            'question_assets': question_assets,
        },
    }
    if review:
        payload['question'].update({
            'answer_markdown': '' if image_only or not answers_allowed else revision.answer_markdown,
            'answer_source': revision.answer_source,
            'answer_assets': [
                {
                    'id': link.asset.pk,
                    'url': f'/api/drill/assets/{link.asset.pk}/?v={link.asset.sha256[:16]}',
                    'width': link.asset.width,
                    'height': link.asset.height,
                    'position': link.position,
                }
                for link in revision_assets if link.asset_type == 'answer_crop' and answers_allowed
            ],
            'mastery_state': (
                'mastered' if latest_result in ('done', 'correct')
                else 'review' if latest_result == 'review' else 'unattempted'
            ),
        })
    return payload


def exam_paper_payload(paper, *, review=False):
    items = list(paper.items.all())
    latest_by_question = {}
    states = {row['question_id']: row for row in QuestionUserState.objects.filter(
        user=paper.user, question_id__in=[item.question_id for item in items],
    ).values('question_id', 'is_favorite', 'version')} if review and items else {}
    if review and items:
        attempts = QuestionAttempt.objects.filter(
            user=paper.user,
            question_id__in=[item.question_id for item in items],
        ).only('question_id', 'result', 'created_at').order_by(
            'question_id', '-created_at', '-pk',
        )
        # Avoid PostgreSQL-only DISTINCT ON: local/CI SQLite must exercise the
        # same review semantics as production.
        for attempt in attempts:
            latest_by_question.setdefault(attempt.question_id, attempt.result)
    return {
        'uuid': str(paper.uuid),
        'title': paper.blueprint.title,
        'blueprint': paper.blueprint.code,
        'mode': paper.mode,
        'status': paper.status,
        'seed': paper.seed,
        'duration_minutes': paper.blueprint.duration_minutes,
        'total_score': paper.blueprint.total_score,
        'created_at': paper.created_at,
        'started_at': paper.started_at,
        'completed_at': paper.completed_at,
        **({'grading': paper.generation_options.get('grading')} if review else {}),
        'items': [
            paper_item_payload(
                item,
                review=review,
                answers_allowed=paper.status == 'completed',
                user_state=states.get(item.question_id),
                image_only=paper.blueprint.code.startswith(('math2-focus-', 'ei-focus-')),
                latest_result=latest_by_question.get(item.question_id),
            )
            for item in items
        ],
    }


def topic_breadcrumbs(topic):
    result = []
    visited = set()
    cursor = topic
    while cursor is not None and cursor.pk not in visited:
        visited.add(cursor.pk)
        result.append({
            'id': cursor.pk,
            'title': cursor.display_title or cursor.title,
            'level': cursor.level,
        })
        cursor = cursor.parent
    return list(reversed(result))


def navigation_queryset(question, request):
    selected_collection = request.query_params.get('collection') in SELECTED_COLLECTIONS
    queryset = filter_collection(workspace_questions(request).filter(is_practiceable=True), request)
    document_id = request.query_params.get('document')
    topic_id = request.query_params.get('topic')
    source_category = request.query_params.get('source_category', '').strip()
    search = request.query_params.get('q', '').strip()
    marker = request.query_params.get('marker', '').strip()
    if document_id:
        queryset = queryset.filter(document_id=document_id)
    elif not selected_collection:
        queryset = queryset.filter(document_id=question.document_id)
    if topic_id:
        queryset = queryset.filter(similarity_topic_id=topic_id)
    elif not source_category and not selected_collection:
        queryset = queryset.filter(source_category=question.source_category)
    if source_category in {choice[0] for choice in Question.SOURCE_CATEGORY_CHOICES}:
        queryset = queryset.filter(source_category=source_category)
    from .search.service import membership
    queryset, _plan, _state, _version, _hybrid = membership(queryset, request, request_workspace(request), pin_version=False, materialize_candidates=False)
    return filter_exam_type(queryset, request.query_params).order_by('document_id', 'question_order', 'pk')


def navigation_with_latest_result(queryset, user):
    latest = QuestionAttempt.objects.filter(
        user=user,
        question_id=OuterRef('pk'),
    ).order_by('-created_at', '-pk')
    return queryset.annotate(
        next_latest_result=Subquery(latest.values('result')[:1]),
    )


def list_context_navigation(request, question):
    source = request.query_params.get('from')
    if source == 'collection':
        field = {'favorite': 'is_favorite', 'review_later': 'review_later'}.get(
            request.query_params.get('collection'),
        )
        if not field:
            return None
        ids = QuestionUserState.objects.filter(
            user=request.user,
            question__is_practiceable=True,
            question__document__workspace=request_workspace(request),
            **{field: True},
        ).order_by('-updated_at', '-pk').values_list('question_id', flat=True)
    elif source == 'insight':
        return_path = urlsplit(request.query_params.get('insight_return', ''))
        if return_path.path != '/insight' or return_path.netloc or return_path.scheme:
            return None
        params = {key: values[-1] for key, values in parse_qs(return_path.query).items()}
        filtered = insight_filtered_querysets(request, params)
        if isinstance(filtered, Response):
            return None
        attempts, notes, *_ = filtered
        list_kind = request.query_params.get('insight_list')
        if list_kind == 'attempts':
            ids = attempts.values_list('question_id', flat=True)
        elif list_kind == 'notes':
            ids = notes.values_list('question_id', flat=True)
        else:
            return None
    else:
        return None

    # The History attempts list can contain several submissions for one question.
    # Keep its first visible occurrence so a page turn always changes question.
    ordered_ids = list(dict.fromkeys(ids))
    if question.pk not in ordered_ids:
        return {key: None for key in (
            'previous_question_uuid', 'sequential_next_question_uuid', 'next_question_uuid',
            'next_overdue_review_uuid', 'next_review_uuid',
            'previous_overdue_review_uuid', 'previous_review_uuid',
            'next_unattempted_question_uuid', 'previous_unattempted_question_uuid',
        )}
    latest = QuestionAttempt.objects.filter(
        user=request.user, question_id=OuterRef('pk'),
    ).order_by('-created_at', '-pk')
    rows = {
        pk: (str(uuid), result, attempted_at)
        for pk, uuid, result, attempted_at in Question.objects.filter(
            pk__in=ordered_ids, is_practiceable=True,
            document__workspace=request_workspace(request),
        ).annotate(
            nav_result=Subquery(latest.values('result')[:1]),
            nav_at=Subquery(latest.values('created_at')[:1]),
        ).values_list('pk', 'uuid', 'nav_result', 'nav_at')
    }
    index = ordered_ids.index(question.pk)
    cutoff = timezone.now() - datetime.timedelta(days=5)

    def find(indices, predicate=lambda _row: True):
        return next((rows[pk][0] for pk in indices if pk in rows and predicate(rows[pk])), None)

    def is_review(row):
        return row[1] == 'review' and (row[2] is None or row[2] > cutoff)

    def is_overdue(row):
        return row[1] == 'review' and row[2] is not None and row[2] <= cutoff

    after = ordered_ids[index + 1:]
    return {
        'previous_question_uuid': find(reversed(ordered_ids[:index])),
        'sequential_next_question_uuid': find(after),
        'next_question_uuid': find(after, lambda row: row[1] not in {'done', 'correct'}),
        'next_overdue_review_uuid': find(after, is_overdue),
        'next_review_uuid': find(after, is_review),
        'next_unattempted_question_uuid': find([*after, *ordered_ids[:index]], lambda row: row[1] in (None, 'reset')),
        'previous_unattempted_question_uuid': find([*reversed(ordered_ids[:index]), *reversed(after)], lambda row: row[1] in (None, 'reset')),
        'previous_overdue_review_uuid': find(reversed(ordered_ids[:index]), is_overdue),
        'previous_review_uuid': find(reversed(ordered_ids[:index]), is_review),
    }


def unmastered_navigation(queryset, user):
    """Keep navigation user-scoped and skip questions already mastered."""
    return navigation_with_latest_result(queryset, user).filter(
        Q(next_latest_result__isnull=True)
        | Q(next_latest_result__in=('review', 'reset')),
    )


def navigation_position(question, *, following):
    """Compare the existing document/order/pk navigation key without materializing rows."""
    lookup = 'gt' if following else 'lt'
    return (
        Q(**{f'document_id__{lookup}': question.document_id})
        | Q(document_id=question.document_id, **{f'question_order__{lookup}': question.question_order})
        | Q(document_id=question.document_id, question_order=question.question_order,
            **{f'pk__{lookup}': question.pk})
    )


def unattempted_question_navigation(question, request, rows=None):
    """Use the existing unattempted state (no attempt or latest reset), in scope.

    Selected scopes already materialize their ordered latest states; reuse them.
    Ordinary scopes use two bounded lookups, wrapping only within the same filters.
    """
    if rows is not None:
        position = next((i for i, row in enumerate(rows) if row[0] == question.pk), -1)
        candidates = [row for row in rows if row[0] != question.pk and row[2] in (None, 'reset')]
        if position < 0:
            following = candidates[0][1] if candidates else None
            previous = candidates[-1][1] if candidates else None
        else:
            after = [row for row in rows[position + 1:] if row[0] != question.pk and row[2] in (None, 'reset')]
            before = [row for row in rows[:position] if row[0] != question.pk and row[2] in (None, 'reset')]
            following = (after or before or [[None, None]])[0][1]
            previous = (before or after or [[None, None]])[-1][1]
    else:
        scope = navigation_queryset(question, request).exclude(pk=question.pk)
        if request.query_params.get('unattempted') != '1':
            scope = navigation_with_latest_result(scope, request.user).filter(
                Q(next_latest_result__isnull=True) | Q(next_latest_result='reset'),
            )
        following = scope.order_by(
            Case(When(navigation_position(question, following=True), then=Value(0)), default=Value(1)),
            'document_id', 'question_order', 'pk',
        ).values_list('uuid', flat=True).first()
        previous = scope.order_by(
            Case(When(navigation_position(question, following=False), then=Value(0)), default=Value(1)),
            '-document_id', '-question_order', '-pk',
        ).values_list('uuid', flat=True).first()
    return {
        'next_unattempted_question_uuid': str(following) if following else None,
        'previous_unattempted_question_uuid': str(previous) if previous else None,
    }


def ordinary_question_navigation(question, request):
    scope = navigation_queryset(question, request)
    rows = None
    if request.query_params.get('collection') in SELECTED_COLLECTIONS:
        # Selected manifests produce complex filters. Repeated range lookups were
        # slower in PostgreSQL benchmarks, so retain one bulk scope query here.
        rows = list(navigation_with_latest_result(scope, request.user).values_list(
            'pk', 'uuid', 'next_latest_result',
        ))
        position = next((i for i, row in enumerate(rows) if row[0] == question.pk), -1)
        previous = rows[position - 1][1] if position > 0 else None
        following = next_unmastered_question(question, request, rows)
    else:
        contains_current = scope.filter(pk=question.pk).exists()
        previous = None
        if contains_current:
            previous = scope.filter(navigation_position(question, following=False)).order_by(
                '-document_id', '-question_order', '-pk',
            ).values_list('uuid', flat=True).first()
            scope = scope.filter(navigation_position(question, following=True))
        # The unattempted scope already restricts the same latest result to null/reset.
        # Avoid repeating that correlated subquery a second time.
        eligible = scope if request.query_params.get('unattempted') == '1' else unmastered_navigation(scope, request.user)
        candidate = eligible.values_list('uuid', flat=True).first()
        # Passing an empty list skips the already exhausted local scope while
        # retaining the established cross-document/source fallback and wrap rules.
        following = candidate or next_unmastered_question(question, request, [])
    overdue = next_review_question(question, request, overdue=True)
    review = next_review_question(question, request, overdue=False)
    # Each forward lookup already wraps through the entire same eligible pool.
    # If it found nothing, the reverse lookup cannot find a row either.
    return {
        'previous_question_uuid': str(previous) if previous else None,
        'next_question_uuid': str(following) if following else None,
        'sequential_next_question_uuid': next_sequential_question(question, request),
        'next_overdue_review_uuid': overdue,
        'next_review_uuid': review,
        'previous_overdue_review_uuid': previous_review_question(question, request, overdue=True) if overdue else None,
        'previous_review_uuid': previous_review_question(question, request, overdue=False) if review else None,
        **unattempted_question_navigation(question, request, rows),
    }


def next_unmastered_question(question, request, navigation):
    """Return the next eligible question, crossing topic/book boundaries and wrapping once."""
    position = next(
        (index for index, item in enumerate(navigation) if item[0] == question.pk),
        -1,
    )
    for pk, question_uuid, latest_result, *_rest in navigation[position + 1:]:
        if latest_result not in {'done', 'correct'}:
            return question_uuid

    # The current filtered topic or book has ended. Continue through the same
    # question source category across the workspace, then wrap to its first
    # remaining question. This preserves past-exam/mock continuity while making
    # the next action useful at every topic and book boundary.
    fallback = workspace_questions(request).filter(is_practiceable=True).exclude(pk=question.pk)
    fallback = filter_collection(fallback, request) if request.query_params.get('collection') in SELECTED_COLLECTIONS else fallback.filter(source_category=question.source_category)
    fallback = unmastered_navigation(filter_exam_type(fallback,request.query_params), request.user).order_by(
        'document_id', 'question_order', 'pk',
    )
    current_key = (question.document_id, question.question_order, question.pk)
    following = fallback.filter(
        Q(document_id__gt=current_key[0])
        | Q(document_id=current_key[0], question_order__gt=current_key[1])
        | Q(
            document_id=current_key[0],
            question_order=current_key[1],
            pk__gt=current_key[2],
        )
    ).values_list('uuid', flat=True).first()
    if following:
        return following
    return fallback.values_list('uuid', flat=True).first()


def next_sequential_question(question, request):
    queryset = workspace_questions(request).filter(is_practiceable=True).exclude(pk=question.pk)
    queryset = filter_collection(queryset, request) if request.query_params.get('collection') in SELECTED_COLLECTIONS else queryset.filter(source_category=question.source_category)
    queryset = filter_exam_type(queryset,request.query_params)
    queryset = queryset.order_by('document_id', 'question_order', 'pk')
    current_key = (question.document_id, question.question_order, question.pk)
    following = queryset.filter(
        Q(document_id__gt=current_key[0])
        | Q(document_id=current_key[0], question_order__gt=current_key[1])
        | Q(document_id=current_key[0], question_order=current_key[1], pk__gt=current_key[2])
    ).values_list('uuid', flat=True).first()
    return following or queryset.values_list('uuid', flat=True).first()


def next_review_question(question, request, *, overdue):
    latest = QuestionAttempt.objects.filter(
        user=request.user, question_id=OuterRef('pk'),
    ).order_by('-created_at', '-pk')
    cutoff = timezone.now() - datetime.timedelta(days=5)
    queryset = workspace_questions(request).filter(is_practiceable=True).exclude(pk=question.pk)
    queryset = filter_collection(queryset, request) if request.query_params.get('collection') in SELECTED_COLLECTIONS else queryset.filter(source_category=question.source_category)
    queryset = filter_exam_type(queryset,request.query_params)
    queryset = queryset.annotate(
        review_result=Subquery(latest.values('result')[:1]),
        review_created_at=Subquery(latest.values('created_at')[:1]),
    ).filter(review_result='review')
    queryset = queryset.filter(
        review_created_at__lte=cutoff,
    ) if overdue else queryset.filter(review_created_at__gt=cutoff)
    queryset = queryset.order_by('document_id', 'question_order', 'pk')
    current_key = (question.document_id, question.question_order, question.pk)
    following = queryset.filter(
        Q(document_id__gt=current_key[0])
        | Q(document_id=current_key[0], question_order__gt=current_key[1])
        | Q(document_id=current_key[0], question_order=current_key[1], pk__gt=current_key[2])
    ).values_list('uuid', flat=True).first()
    return following or queryset.values_list('uuid', flat=True).first()


def previous_review_question(question, request, *, overdue):
    """Return the previous review question in the same workspace/source, wrapping once."""
    latest = QuestionAttempt.objects.filter(
        user=request.user, question_id=OuterRef('pk'),
    ).order_by('-created_at', '-pk')
    cutoff = timezone.now() - datetime.timedelta(days=5)
    queryset = workspace_questions(request).filter(is_practiceable=True).exclude(pk=question.pk)
    queryset = filter_collection(queryset, request) if request.query_params.get('collection') in SELECTED_COLLECTIONS else queryset.filter(source_category=question.source_category)
    queryset = filter_exam_type(queryset,request.query_params)
    queryset = queryset.annotate(
        review_result=Subquery(latest.values('result')[:1]),
        review_created_at=Subquery(latest.values('created_at')[:1]),
    ).filter(review_result='review')
    queryset = queryset.filter(
        review_created_at__lte=cutoff,
    ) if overdue else queryset.filter(review_created_at__gt=cutoff)
    queryset = queryset.order_by('-document_id', '-question_order', '-pk')
    current_key = (question.document_id, question.question_order, question.pk)
    preceding = queryset.filter(
        Q(document_id__lt=current_key[0])
        | Q(document_id=current_key[0], question_order__lt=current_key[1])
        | Q(document_id=current_key[0], question_order=current_key[1], pk__lt=current_key[2])
    ).values_list('uuid', flat=True).first()
    return preceding or queryset.values_list('uuid', flat=True).first()


class DrillCatalogView(APIView):
    def get(self, request):
        workspace = request_workspace(request)
        documents = QuestionDocument.objects.filter(workspace=workspace).annotate(
            imported_count=Count('questions', distinct=True),
            question_count=Count(
                'questions', filter=Q(questions__is_practiceable=True), distinct=True,
            ),
            past_exam_count=Count(
                'questions',
                filter=Q(questions__source_category='past_exam', questions__is_practiceable=True),
                distinct=True,
            ),
            attempted_count=Count(
                'questions',
                filter=Q(
                    questions__is_practiceable=True,
                    questions__attempts__user=request.user,
                    questions__attempts__result__in=('done', 'correct', 'review'),
                ),
                distinct=True,
            ),
        ).filter(question_count__gt=0)
        topics = QuestionTopic.objects.filter(
            document__workspace=workspace,
            similar_questions__is_practiceable=True,
            level__lte=4,
        ).annotate(
            question_count=Count(
                'similar_questions',
                filter=Q(similar_questions__is_practiceable=True),
            ),
        ).select_related(
            'document', 'parent', 'parent__parent', 'parent__parent__parent',
        ).order_by('document_id', 'sort_order')
        category_counts = {
            row['source_category']: row['count']
            for row in Question.objects.filter(
                document__workspace=workspace, is_practiceable=True,
            ).values(
                'source_category',
            ).annotate(count=Count('id'))
        }
        imported_count = Question.objects.filter(document__workspace=workspace).count()
        practiceable_count = Question.objects.filter(
            document__workspace=workspace, is_practiceable=True,
        ).count()
        available_titles = [
            document.display_title or document.title
            for document in documents
        ]
        missing_titles = []
        if workspace == 'drill' and not any('一元微分' in title for title in available_titles):
            missing_titles.append('一元微分 / Single-variable differentiation')
        return Response({
            'summary': {
                'imported_count': imported_count,
                'practiceable_count': practiceable_count,
                'outline_count': imported_count - practiceable_count,
                'categories': [
                    {
                        'value': value,
                        'label': label,
                        'count': category_counts.get(value, 0),
                    }
                    for value, label in SOURCE_LABELS.items()
                ],
            },
            'coverage': {
                'available': available_titles,
                'missing': missing_titles,
                'source_archive_checked': True,
            },
            'documents': [
                {
                    'id': item.pk,
                    'title': item.display_title or item.title,
                    'author': item.author,
                    'attribution': item.attribution,
                    'question_count': item.question_count,
                    'imported_count': item.imported_count,
                    'past_exam_count': item.past_exam_count,
                    'attempted_count': item.attempted_count,
                }
                for item in documents
            ],
            'topics': [
                {
                    'id': item.pk,
                    'document_id': item.document_id,
                    'title': item.display_title or item.title,
                    'path': ' / '.join(
                        crumb['title'] for crumb in topic_breadcrumbs(item)
                    ),
                    'level': item.level,
                    'question_count': item.question_count,
                }
                for item in topics
            ],
        })


class DrillQuestionListView(APIView):
    def get(self, request):
        from .search.service import question_list_response
        return question_list_response(request)


class DrillPaperGenerateView(APIView):
    """Generate an ephemeral, user-scoped paper without persisting duplicate rows."""

    def post(self, request):
        import secrets

        serializer = PaperGenerateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        queryset = workspace_questions(request).filter(is_practiceable=True)
        if data.get('document'):
            queryset = queryset.filter(document_id=data['document'])
        if data.get('topic'):
            queryset = queryset.filter(similarity_topic_id=data['topic'])
        if data.get('source_category'):
            queryset = queryset.filter(source_category=data['source_category'])
        if data['unattempted']:
            attempted = QuestionAttempt.objects.filter(
                user=request.user,
                result__in=('done', 'correct', 'review'),
            ).values_list('question_id', flat=True)
            queryset = queryset.exclude(id__in=attempted)
        candidate_ids = list(queryset.values_list('id', flat=True))
        requested = data['count']
        if not candidate_ids:
            return Response({'detail': 'No questions match these filters.'}, status=400)
        selected_ids = secrets.SystemRandom().sample(candidate_ids, min(requested, len(candidate_ids)))
        questions = {
            item.pk: item for item in question_progress(
                workspace_questions(request).filter(pk__in=selected_ids).select_related('document', 'similarity_topic'),
                request.user,
            )
        }
        return Response({
            'requested_count': requested,
            'available_count': len(candidate_ids),
            'questions': [summary_payload(questions[pk]) for pk in selected_ids],
        })


class DrillBlueprintListView(APIView):
    def get(self, request):
        blueprints = ExamBlueprint.objects.filter(
            subject='ei' if request_workspace(request) == 'ei' else 'math2', is_active=True,
        ).prefetch_related('sections').order_by('mode', '-version')
        return Response({
            'results': [
                {
                    'uuid': str(blueprint.uuid),
                    'code': blueprint.code,
                    'title': blueprint.title,
                    'mode': blueprint.mode,
                    'version': blueprint.version,
                    'duration_minutes': blueprint.duration_minutes,
                    'total_score': blueprint.total_score,
                    'cooldown_days': blueprint.cooldown_days,
                    'question_count': sum(item.question_count for item in blueprint.sections.all()),
                    'sections': [
                        {
                            'title': item.title,
                            'question_type': item.question_type,
                            'question_count': item.question_count,
                            'score_per_question': float(item.score_per_question),
                        }
                        for item in blueprint.sections.all()
                    ],
                }
                for blueprint in blueprints
            ],
        })


class DrillPaperListCreateView(APIView):
    def get(self, request):
        papers = ExamPaper.objects.filter(user=request.user, blueprint__subject='ei' if request_workspace(request) == 'ei' else 'math2').exclude(blueprint__code__startswith='special-practice-').select_related('blueprint').annotate(
            question_count=Count('items'),
            answered_count=Count('items', filter=~Q(items__result='unanswered')),
            correct_count=Count('items', filter=Q(items__result='correct')),
            time_spent_seconds=Sum('items__time_spent_seconds'),
            earned_score=Sum('items__score', filter=Q(items__result='correct')),
            self_score_total=Sum('items__self_score'),
        )[:100]
        return Response({'results': [
            {
                'uuid': str(paper.uuid),
                'title': paper.generation_options.get('grading', {}).get('title', paper.blueprint.title),
                'blueprint': paper.blueprint.code,
                'mode': paper.mode,
                'status': paper.status,
                'created_at': paper.created_at,
                'completed_at': paper.completed_at,
                'duration_minutes': paper.blueprint.duration_minutes,
                'total_score': paper.blueprint.total_score,
                'question_count': paper.question_count,
                'answered_count': paper.answered_count,
                'correct_count': paper.correct_count,
                'time_spent_seconds': paper.generation_options.get('grading', {}).get('actual_duration_seconds', paper.time_spent_seconds or 0),
                'earned_score': paper.generation_options.get('grading', {}).get('score', float(paper.self_score_total if paper.self_score_total is not None else paper.earned_score or 0)),
                'has_grading': bool(paper.generation_options.get('grading')),
                'grading_date': paper.generation_options.get('grading', {}).get('exam_date'),
            }
            for paper in papers
        ]})

    def post(self, request):
        serializer = ExamPaperCreateSerializer(data=request.data, context={'workspace': request_workspace(request)})
        serializer.is_valid(raise_exception=True)
        values = serializer.validated_data
        try:
            paper = PaperGenerator().generate(
                user=request.user,
                blueprint=values['blueprint'],
                seed=values.get('seed'),
                include_mastered=values['include_mastered'],
                cooldown_days=values.get('cooldown_days'),
                exclude_review=values.get('exclude_review', False),
                document_ids=values.get('document_ids'),
                topic_ids=values.get('topic_ids'),
            )
        except PaperGenerationError as error:
            return Response({
                'detail': str(error),
                'section': error.section,
                'required': error.required,
                'available': error.available,
            }, status=status.HTTP_400_BAD_REQUEST)
        paper = paper_queryset(request.user).get(pk=paper.pk)
        return Response(exam_paper_payload(paper), status=status.HTTP_201_CREATED)


class DrillPaperDetailView(APIView):
    def get_object(self, request, paper_uuid):
        return get_object_or_404(paper_queryset(request.user), uuid=paper_uuid, blueprint__subject='ei' if request_workspace(request) == 'ei' else 'math2')

    def get(self, request, paper_uuid):
        return Response(exam_paper_payload(self.get_object(request, paper_uuid)))

    def delete(self, request, paper_uuid):
        paper = self.get_object(request, paper_uuid)
        paper.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)

    def patch(self, request, paper_uuid):
        serializer = ExamPaperStatusSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        paper = self.get_object(request, paper_uuid)
        now = timezone.now()
        if serializer.validated_data['action'] == 'start':
            if paper.started_at is None:
                paper.started_at = now
            if paper.status == 'generated':
                paper.status = 'in_progress'
            paper.save(update_fields=('started_at', 'status'))
        else:
            if paper.started_at is None:
                paper.started_at = now
            paper.completed_at = now
            paper.status = 'completed'
            paper.save(update_fields=('started_at', 'completed_at', 'status'))
        return Response(exam_paper_payload(paper_queryset(request.user).get(pk=paper.pk)))


class DrillPaperReviewView(APIView):
    def get(self, request, paper_uuid):
        paper = get_object_or_404(paper_queryset(request.user), uuid=paper_uuid, blueprint__subject='ei' if request_workspace(request) == 'ei' else 'math2')
        return Response(exam_paper_payload(paper, review=True))


class DrillPaperShareView(APIView):
    @transaction.atomic
    def post(self, request, paper_uuid):
        paper = get_object_or_404(
            ExamPaper.objects.select_for_update(of=('self',)).select_related('blueprint'),
            uuid=paper_uuid,
            user=request.user,
        )
        workspace = 'ei' if paper.blueprint.subject == 'ei' else 'drill'
        if request_workspace(request) != workspace:
            raise Http404
        _share, raw_token, created = DrillContentShare.get_or_issue(
            owner=request.user,
            workspace=workspace,
            paper=paper,
        )
        for item in paper.items.select_related('question').order_by('position'):
            DrillContentShare.get_or_issue(owner=request.user, workspace=workspace, question=item.question)

        share_url = public_share_url(request, workspace, raw_token)
        return Response({
            'share_url': share_url,
            'markdown_url': f'{share_url}/content.md',
        }, status=status.HTTP_201_CREATED if created else status.HTTP_200_OK)


class DrillPaperItemReplaceView(APIView):
    def post(self, request, paper_uuid, position):
        serializer = ExamPaperItemReplaceSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        with transaction.atomic():
            # Every position on this paper shares one lock, including share creation.
            paper = get_object_or_404(
                ExamPaper.objects.select_for_update(of=('self',)).select_related('blueprint', 'user'),
                uuid=paper_uuid, user=request.user,
                blueprint__subject='ei' if request_workspace(request) == 'ei' else 'math2')
            item = get_object_or_404(paper.items.select_related('section', 'question', 'question_revision'), position=position)
            if item.question.uuid != serializer.validated_data['expected_question_uuid']:
                return Response({'detail': '本题已被更换，请刷新试卷后重试。', 'code': 'stale_paper_item'}, status=409)
            if paper.public_shares.filter(is_active=True, revoked_at__isnull=True).exists():
                return Response({'detail': '为保持已分享试卷的题目与顺序不变，不能更换本题；请使用新试卷操作。',
                                 'code': 'paper_already_shared'}, status=409)
            try:
                replacement = PaperGenerator().replace_item(paper=paper, item=item,
                    question_uuid=serializer.validated_data.get('question_uuid'))
            except PaperGenerationError as error:
                return Response({'detail': str(error), 'section': error.section,
                                 'required': error.required, 'available': error.available}, status=400)
            payload = exam_paper_payload(paper_queryset(request.user).get(pk=paper.pk), review=True)
            payload['replacement'] = replacement
        return Response(payload)


class DrillPaperItemView(APIView):
    def patch(self, request, paper_uuid, position):
        serializer = ExamPaperItemUpdateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        expected_question_uuid = serializer.validated_data.pop('expected_question_uuid', None)
        with transaction.atomic():
            paper = get_object_or_404(
                ExamPaper.objects.select_for_update(), uuid=paper_uuid, user=request.user,
                blueprint__subject='ei' if request_workspace(request) == 'ei' else 'math2')
            item = get_object_or_404(
                ExamPaperItem.objects.select_for_update().select_related('paper', 'section'),
                paper=paper,
                paper__user=request.user,
                paper__blueprint__subject='ei' if request_workspace(request) == 'ei' else 'math2',
                position=position,
            )
            if expected_question_uuid is not None and item.question.uuid != expected_question_uuid:
                return Response({'detail': '本题已被更换，请刷新试卷后重试。', 'code': 'stale_paper_item'}, status=409)
            score = serializer.validated_data.get('self_score')
            if score is not None and (score > item.score or (
                item.section.question_type in ('single_choice', 'fill_blank') and score not in (0, item.score)
            )):
                return Response({'detail': '小题只能取0分或满分；大题分数不能超过该题满分。'}, status=400)
            previous_result = item.result
            for field, value in serializer.validated_data.items():
                setattr(item, field, value)
            item.submitted_at = timezone.now()
            item.save(update_fields=(*serializer.validated_data.keys(), 'submitted_at'))
            if item.result != previous_result and item.result in ('correct', 'incorrect', 'review'):
                QuestionAttempt.objects.create(
                    user=request.user,
                    question=item.question,
                    result='correct' if item.result == 'correct' else 'review',
                )
        return Response({
            'position': item.position,
            'user_answer': item.user_answer,
            'self_score': float(item.self_score) if item.self_score is not None else None,
            'self_note': item.self_note,
            'result': item.result,
            'time_spent_seconds': item.time_spent_seconds,
            'submitted_at': item.submitted_at,
        })


class DrillPaperPdfView(APIView):
    def get(self, request, paper_uuid, kind):
        if kind not in ('questions', 'solutions'):
            raise Http404
        paper = get_object_or_404(paper_queryset(request.user), uuid=paper_uuid, blueprint__subject='ei' if request_workspace(request) == 'ei' else 'math2')
        pdf = render_paper_pdf(paper, solutions=kind == 'solutions')
        response = HttpResponse(pdf, content_type='application/pdf')
        response['Content-Disposition'] = f'attachment; filename="{paper.blueprint.subject}-{paper.uuid}-{kind}.pdf"'
        response['Cache-Control'] = 'private, no-store'
        response['X-Content-Type-Options'] = 'nosniff'
        return response




class DrillQuestionDetailView(APIView):
    def get(self, request, question_uuid):
        assets = QuestionAsset.objects.only(
            'id', 'question_id', 'position', 'asset_type', 'width', 'height', 'mime_type', 'sha256',
        )
        question = get_object_or_404(
            question_progress(
                workspace_questions(request).select_related(
                    'document', 'topic', 'similarity_topic', 'exam_type',
                ).prefetch_related(Prefetch('assets', queryset=assets)),
                request.user, include_latest=False, include_user_state=False,
            ),
            uuid=question_uuid,
        )
        # Validate format parameters even when list-context navigation overrides them.
        # This preserves the existing 400 response without evaluating unused queries.
        filter_exam_type(Question.objects.none(), request.query_params)
        context_navigation = list_context_navigation(request, question)
        navigation = (context_navigation if context_navigation is not None
                      else ordinary_question_navigation(question, request))
        latest = QuestionAttempt.objects.filter(
            user=request.user, question=question,
        ).order_by('-created_at', '-pk').first()
        # The full latest Attempt is already needed for diagnosis/confidence.
        # Reuse it rather than evaluating two identical scalar subqueries.
        question.latest_result = latest.result if latest else None
        question.latest_attempted_at = latest.created_at if latest else None
        last_timed = latest
        if latest and (latest.result not in ('done', 'correct', 'review')
                       or latest.time_spent_seconds is None):
            last_timed = QuestionAttempt.objects.filter(
                user=request.user,
                question=question,
                result__in=('done', 'correct', 'review'),
                time_spent_seconds__isnull=False,
            ).order_by('-created_at', '-pk').first()
        user_state = QuestionUserState.objects.filter(
            user=request.user, question=question,
        ).first()
        # Detail already needs this full state for note/version. Reuse it instead
        # of separately querying favorite, review-later and note in its SELECT.
        question.is_favorite = user_state.is_favorite if user_state else False
        question.review_later = user_state.review_later if user_state else False
        question.saved_note = user_state.note if user_state else None
        review_plan = QuestionReviewPlan.objects.filter(
            user=request.user, question=question,
        ).first()
        marker_codes = list(QuestionMarker.objects.filter(
            user=request.user, question=question,
        ).order_by('created_at', 'pk').values_list('code', flat=True))
        payload = summary_payload(question)
        classification = getattr(question, 'exam_type', None)
        payload['classification'] = ({
            'question_type': classification.question_type,
            'classification_version': classification.classification_version,
            'updated_at': classification.updated_at.isoformat(),
            'classification_source': classification.classification_source,
            'model_id': classification.model_id,
            'review_required': classification.review_required,
            'review_reasons': classification.review_reasons,
            'reason': classification.reason,
        } if classification else None)
        payload.update({
            'prompt_text': question.prompt_text,
            'latex_text': question.latex_text,
            'content_mode': question.content_mode,
            'formula_source': 'tex' if question.latex_text else 'original_pdf_crop',
            'document_author': question.document.author,
            'document_attribution': question.document.attribution,
            'confidence': latest.confidence if latest else None,
            'last_time_spent_seconds': last_timed.time_spent_seconds if last_timed else None,
            'last_timed_at': last_timed.created_at if last_timed else None,
            'note': user_state.note if user_state else (latest.note if latest else ''),
            'state_version': user_state.version if user_state else 0,
            'markers': marker_codes,
            'review_overdue': bool(
                latest and latest.result == 'review'
                and latest.created_at <= timezone.now() - datetime.timedelta(days=5)
            ),
            'latest_diagnosis': attempt_payload(latest) if latest else None,
            'review_plan': review_plan_payload(review_plan),
            'breadcrumbs': topic_breadcrumbs(question.topic),
            'question_assets': [
                {
                    'id': asset.pk,
                    'url': f'/api/drill/assets/{asset.pk}/?v={asset.sha256[:16]}',
                    'width': asset.width,
                    'height': asset.height,
                    'position': asset.position,
                }
                for asset in question.assets.all() if asset.asset_type == 'question_crop'
            ],
            'answer_assets': [
                {
                    'id': asset.pk,
                    'url': f'/api/drill/assets/{asset.pk}/?v={asset.sha256[:16]}',
                    'width': asset.width,
                    'height': asset.height,
                    'position': asset.position,
                }
                for asset in question.assets.all() if asset.asset_type == 'answer_crop'
            ],
            'has_answer': any(asset.asset_type == 'answer_crop' for asset in question.assets.all()),
            'answer_markdown': question.answer_markdown,
            'answer_source': question.answer_source,
            'answer_confidence': question.answer_confidence,
            'answer_generated_at': question.answer_generated_at,
            'assets': [
                {
                    'id': asset.pk,
                    'url': f'/api/drill/assets/{asset.pk}/?v={asset.sha256[:16]}',
                    'width': asset.width,
                    'height': asset.height,
                    'position': asset.position,
                }
                for asset in question.assets.all() if asset.asset_type == 'question_crop'
            ],
        })
        payload.update({key: str(value) if value is not None else None
                        for key, value in navigation.items()})
        from drill_sources.presentation import attach_source_context
        attach_source_context(payload, question, request)
        return Response(payload)


class DrillQuestionShareView(APIView):
    def post(self, request, question_uuid):
        workspace = request_workspace(request)
        question = get_object_or_404(
            Question.objects.select_related('document'),
            uuid=question_uuid,
            document__workspace=workspace,
            is_practiceable=True,
        )
        _share, raw_token, created = DrillContentShare.get_or_issue(
            owner=request.user,
            workspace=workspace,
            question=question,
        )
        share_url = public_share_url(request, workspace, raw_token)
        return Response({
            'share_url': share_url,
            'markdown_url': f'{share_url}/content.md',
        }, status=status.HTTP_201_CREATED if created else status.HTTP_200_OK)


class EiCockpitView(APIView):
    """High-density, evidence-based 892 syllabus dashboard."""

    def get(self, request):
        if request_workspace(request) != 'ei':
            raise Http404
        now = timezone.now()
        topics = list(syllabus_topics())
        topic_ids = [topic.pk for topic in topics]
        mastery = {
            item.topic_id: item for item in TopicMastery.objects.filter(user=request.user, topic_id__in=topic_ids)
        }
        latest = QuestionAttempt.objects.filter(
            user=request.user, question_id=OuterRef('pk'), result__in=('done', 'correct', 'review'),
        ).order_by('-created_at', '-pk')
        questions = list(Question.objects.filter(
            document__workspace='ei', similarity_topic_id__in=topic_ids, is_practiceable=True,
        ).exclude(syllabus_scope='out_of_scope').annotate(
            cockpit_latest_result=Subquery(latest.values('result')[:1]),
            cockpit_latest_at=Subquery(latest.values('created_at')[:1]),
        ).select_related('similarity_topic').order_by('document_id', 'question_order'))
        questions_by_topic = {}
        for question in questions:
            questions_by_topic.setdefault(question.similarity_topic_id, []).append(question)

        attempt_rows = QuestionAttempt.objects.filter(
            user=request.user,
            question__document__workspace='ei',
            question__similarity_topic_id__in=topic_ids,
            result__in=('done', 'correct', 'review'),
        ).values('question__similarity_topic_id').annotate(
            attempts=Count('id'),
            correct=Count('id', filter=Q(result__in=('done', 'correct'))),
            average_time=Avg('time_spent_seconds'),
            last_attempt=Max('created_at'),
        )
        evidence = {row['question__similarity_topic_id']: row for row in attempt_rows}
        course_rows = {code: {'code': code, 'label': label, 'topics': [], 'counts': {grade: 0 for grade in 'ABCD'}} for code, label, _ in COURSES}
        recommendations = []
        due_count = 0
        for topic in topics:
            title = topic.display_title or topic.title
            code, _label = course_for_title(topic.document.display_title or topic.document.title)
            if not code:
                continue
            record = mastery.get(topic.pk)
            grade = record.grade if record else 'D'
            row = evidence.get(topic.pk, {})
            pool = questions_by_topic.get(topic.pk, [])
            representative = next((q for q in pool if q.cockpit_latest_result not in ('done', 'correct')), pool[0] if pool else None)
            attempts = row.get('attempts', 0)
            correct = row.get('correct', 0)
            accuracy = round(correct * 100 / attempts) if attempts else None
            chapter_title = topic.parent.display_title or topic.parent.title if topic.parent else ''
            matched_requirement, requirement_excerpt = match_official_requirement(code, chapter_title, title)
            official_requirement = topic.syllabus_requirement if topic.syllabus_requirement != 'unspecified' else matched_requirement
            due = bool(record and record.next_review_at and record.next_review_at <= now)
            due_count += int(due)
            topic_payload = {
                'id': topic.pk,
                'chapter': chapter_title,
                'title': title,
                'requirement': official_requirement,
                'requirement_excerpt': requirement_excerpt,
                'grade': grade,
                'attempts': attempts,
                'accuracy': accuracy,
                'average_time_seconds': round(row['average_time']) if row.get('average_time') is not None else None,
                'last_reviewed_at': record.last_reviewed_at if record else row.get('last_attempt'),
                'next_review_at': record.next_review_at if record else None,
                'due': due,
                'correct_streak': record.correct_streak if record else 0,
                'retention_score': record.retention_score if record else 0,
                'representative_question_uuid': str(representative.uuid) if representative else None,
            }
            course_rows[code]['topics'].append(topic_payload)
            course_rows[code]['counts'][grade] += 1
            priority = 0
            reasons = []
            if grade == 'D': priority += 100; reasons.append('Not learned yet')
            elif grade == 'C': priority += 80; reasons.append('Learned but currently weak')
            elif grade == 'B': priority += 45; reasons.append('Understanding is not yet stable')
            if due: priority += 70; reasons.append('Spaced review is due')
            if accuracy is not None and accuracy < 70: priority += 35; reasons.append(f'Recent accuracy is {accuracy}%')
            if row.get('last_attempt') and row['last_attempt'] < now - datetime.timedelta(days=14): priority += 20; reasons.append('Not practised for 14+ days')
            if representative and priority:
                recommendations.append({**topic_payload, 'course': course_rows[code]['label'], 'priority': priority, 'reason': ' · '.join(reasons)})

        courses = []
        total_counts = {grade: 0 for grade in 'ABCD'}
        for code, _label, _needles in COURSES:
            course = course_rows[code]
            total = len(course['topics'])
            covered = total - course['counts']['D']
            course['coverage_percent'] = round(covered * 100 / total) if total else 0
            course['official_syllabus'] = course_syllabus_payload(code)
            for grade in total_counts: total_counts[grade] += course['counts'][grade]
            courses.append(course)
        total = sum(total_counts.values())
        coverage = round((total - total_counts['D']) * 100 / total) if total else 0
        recommendations.sort(key=lambda item: (-item['priority'], item['course'], item['title']))

        type_rows = QuestionAttempt.objects.filter(
            user=request.user, question__document__workspace='ei',
            question__syllabus_scope__in=('in_scope', 'unclassified'),
            result__in=('done', 'correct', 'review'),
        ).annotate(final_type=Coalesce('question__exam_type__question_type',Case(
            When(question__question_type='single_choice',then=Value('choice')),
            When(question__question_type='fill_blank',then=Value('fill')),
            When(question__question_type='solution',then=Value('large')),
            default=Value('unknown'),output_field=CharField()))).values('final_type').annotate(
            count=Count('id'), correct=Count('id', filter=Q(result__in=('done', 'correct'))),
            average_time=Avg('time_spent_seconds'),
        ).order_by('final_type')
        type_stats = [{
            'type': row['final_type'], 'count': row['count'],
            'accuracy': round(row['correct'] * 100 / row['count']) if row['count'] else None,
            'average_time_seconds': round(row['average_time']) if row['average_time'] is not None else None,
        } for row in type_rows]
        weakest = recommendations[0] if recommendations else None
        return Response({
            'exam_overview': EXAM_OVERVIEW,
            'coverage_percent': coverage, 'counts': total_counts, 'due_count': due_count,
            'courses': courses, 'recommendations': recommendations[:12], 'type_stats': type_stats,
            'diagnosis': {
                'largest_gap': f"{weakest['course']}: {weakest['title']}" if weakest else 'No evidence-backed gap yet.',
                'allocation': 'Insufficient course-tagged timer data; diagnosis currently uses question attempts only.',
                'next_focus': weakest['reason'] if weakest else 'Rate syllabus topics or complete representative questions first.',
            },
            'requirement_notice': 'Requirement levels and excerpts are mapped from the official UCAS 892 syllabus compiled on 2025-06-30.',
        })


class EiCockpitTopicView(APIView):
    def patch(self, request, topic_id):
        if request_workspace(request) != 'ei':
            raise Http404
        topic = get_object_or_404(syllabus_topics(), pk=topic_id)
        grade = str(request.data.get('grade', '')).upper()
        if grade not in dict(TopicMastery.GRADE_CHOICES):
            return Response({'grade': ['Choose A, B, C, or D.']}, status=status.HTTP_400_BAD_REQUEST)
        record, _ = TopicMastery.objects.get_or_create(user=request.user, topic=topic)
        apply_mastery_grade(
            record, grade,
            independent=request.data.get('independent') if isinstance(request.data.get('independent'), bool) else None,
            reviewed=bool(request.data.get('reviewed', True)),
            manual=True,
        )
        record.save()
        return Response({
            'topic_id': topic.pk, 'grade': record.grade, 'last_reviewed_at': record.last_reviewed_at,
            'next_review_at': record.next_review_at, 'correct_streak': record.correct_streak,
            'retention_score': record.retention_score,
        })


class DrillErratumView(APIView):
    def get(self, request):
        queryset = QuestionErratum.objects.filter(
            question__document__workspace=request_workspace(request),
        ).select_related('question', 'question__document', 'reporter')
        question_uuid = request.query_params.get('question', '').strip()
        if question_uuid:
            queryset = queryset.filter(question__uuid=question_uuid)
        paginator = PageNumberPagination()
        paginator.page_size = 30
        page = paginator.paginate_queryset(queryset, request)
        return paginator.get_paginated_response([self._payload(item) for item in page])

    def post(self, request):
        from tracker.mobile_auth import idempotency_lookup, idempotency_store

        cached = idempotency_lookup(request, f'drill-erratum:{request_workspace(request)}')
        if cached is not None:
            return Response(cached['data'], status=cached['status'])
        question_uuid = str(request.data.get('question_uuid', '')).strip()
        description = str(request.data.get('description', '')).strip()
        kind = str(request.data.get('kind', 'other')).strip()
        valid_kinds = {value for value, _label in QuestionErratum.KIND_CHOICES}
        if kind not in valid_kinds:
            return Response({'kind': ['Invalid correction type.']}, status=status.HTTP_400_BAD_REQUEST)
        if not description:
            return Response({'description': ['Please describe the correction.']}, status=status.HTTP_400_BAD_REQUEST)
        if len(description) > 4000:
            return Response({'description': ['Keep the report under 4,000 characters.']}, status=status.HTTP_400_BAD_REQUEST)
        question = get_object_or_404(workspace_questions(request), uuid=question_uuid)
        item = QuestionErratum.objects.create(
            question=question, reporter=request.user, kind=kind, description=description,
        )
        payload = self._payload(item)
        idempotency_store(request, f'drill-erratum:{request_workspace(request)}', status.HTTP_201_CREATED, payload)
        return Response(payload, status=status.HTTP_201_CREATED)

    @staticmethod
    def _payload(item):
        return {
            'id': item.pk,
            'question_uuid': str(item.question.uuid),
            'question_label': item.question.display_label or item.question.source_label or f'Question {item.question.question_order}',
            'document': item.question.document.display_title or item.question.document.title,
            'reporter': item.reporter.username if item.reporter else 'Deleted user',
            'kind': item.kind,
            'kind_label': item.get_kind_display(),
            'description': item.description,
            'status': item.status,
            'resolution': item.resolution,
            'created_at': item.created_at,
            'updated_at': item.updated_at,
        }


class DrillSimilarQuestionView(APIView):
    def get(self, request, question_uuid):
        question = get_object_or_404(
            workspace_questions(request).select_related('similarity_topic'),
            uuid=question_uuid,
        )
        if question.similarity_topic_id is None:
            return Response({
                'topic': None,
                'kind': None,
                'counts': {'past_exam': 0, 'practice': 0},
                'results': [],
            })
        base = workspace_questions(request).filter(
            similarity_topic_id=question.similarity_topic_id,
            is_practiceable=True,
        ).exclude(pk=question.pk)
        counts = base.aggregate(
            past_exam=Count('id', filter=Q(source_category='past_exam')),
            practice=Count('id', filter=~Q(source_category='past_exam')),
        )
        kind = request.query_params.get('kind', '').strip()
        if kind == 'past_exam':
            base = base.filter(source_category='past_exam')
        elif kind == 'practice':
            base = base.exclude(source_category='past_exam')
        else:
            return Response({
                'topic': question.similarity_topic.display_title or question.similarity_topic.title,
                'kind': None,
                'counts': counts,
                'results': [],
            })
        queryset = question_progress(
            base.select_related('document', 'similarity_topic'), request.user,
        ).order_by('attempt_count', 'document_id', 'question_order')[:24]
        return Response({
            'topic': question.similarity_topic.display_title or question.similarity_topic.title,
            'kind': kind,
            'counts': counts,
            'results': QuestionSummarySerializer(queryset, many=True).data,
        })


class DrillQuestionAttemptView(APIView):
    @staticmethod
    def _payload(user, question):
        latest = QuestionAttempt.objects.filter(
            user=user,
            question=question,
        ).order_by('-created_at', '-pk').first()
        attempt_count = QuestionAttempt.objects.filter(
            user=user,
            question=question,
            result__in=('done', 'correct', 'review'),
        ).count()
        latest_result = latest.result if latest else None
        last_timed = QuestionAttempt.objects.filter(
            user=user,
            question=question,
            result__in=('done', 'correct', 'review'),
            time_spent_seconds__isnull=False,
        ).order_by('-created_at', '-pk').first()
        if latest_result == 'review':
            state = 'review'
        elif latest_result in {'done', 'correct'}:
            state = 'mastered'
        else:
            state = 'unattempted'
        user_state = QuestionUserState.objects.filter(user=user, question=question).first()
        review_plan = QuestionReviewPlan.objects.filter(user=user, question=question).first()
        return {
            'attempt_count': attempt_count,
            'latest_result': latest_result,
            'state': state,
            'can_undo': latest is not None,
            'confidence': latest.confidence if latest else None,
            'note': user_state.note if user_state else (latest.note if latest else ''),
            'state_version': user_state.version if user_state else 0,
            'is_favorite': user_state.is_favorite if user_state else False,
            'review_later': user_state.review_later if user_state else False,
            'review_overdue': bool(
                latest and latest.result == 'review'
                and latest.created_at <= timezone.now() - datetime.timedelta(days=5)
            ),
            'last_time_spent_seconds': last_timed.time_spent_seconds if last_timed else None,
            'last_timed_at': last_timed.created_at if last_timed else None,
            'latest_diagnosis': attempt_payload(latest) if latest else None,
            'review_plan': review_plan_payload(review_plan),
        }

    def get(self, request, question_uuid):
        question = get_object_or_404(workspace_questions(request), uuid=question_uuid)
        attempts = QuestionAttempt.objects.filter(
            user=request.user, question=question,
        ).prefetch_related('error_tags').order_by('-created_at', '-pk')
        plan = QuestionReviewPlan.objects.filter(user=request.user, question=question).first()
        return Response({
            'results': [attempt_payload(attempt) for attempt in attempts],
            'review_plan': review_plan_payload(plan),
        })

    def post(self, request, question_uuid):
        serializer = QuestionAttemptCreateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        question = get_object_or_404(workspace_questions(request), uuid=question_uuid)
        result = serializer.validated_data['result']
        submission_key = serializer.validated_data.get('submission_key')
        if submission_key:
            existing = QuestionAttempt.objects.filter(
                user=request.user, question=question, submission_key=submission_key,
            ).prefetch_related('error_tags').first()
            if existing:
                return Response({
                    **attempt_payload(existing),
                    **self._payload(request.user, question),
                    'deduplicated': True,
                })
        with transaction.atomic():
            if serializer.validated_data.get('timing_protocol') == 2:
                from .recovery import _lock
                _lock(request.user)
            # Serialize submissions for this question before the second
            # idempotency check. This closes the double-click/network-retry
            # race on PostgreSQL without relying on a client-side flag.
            Question.objects.select_for_update().get(pk=question.pk)
            if submission_key:
                existing = QuestionAttempt.objects.filter(
                    user=request.user, question=question, submission_key=submission_key,
                ).prefetch_related('error_tags').first()
                if existing:
                    return Response({
                        **attempt_payload(existing),
                        **self._payload(request.user, question),
                        'deduplicated': True,
                    })
            from .recovery import validate_attempt_timing, timing_conflict, _lock
            validate_attempt_timing(serializer.validated_data)
            timing_omitted = serializer.validated_data.get('timing_omit', False)
            if serializer.validated_data.get('timing_protocol') != 2 and QuestionTimingSession.objects.filter(
                user=request.user, question=question, recovery__protocol=2, recovery__finalized=False,
            ).exists():
                raise timing_conflict('timing_protocol_mismatch')
            user_state = QuestionUserState.objects.select_for_update().filter(
                user=request.user, question=question,
            ).first()
            legacy_texts = [
                serializer.validated_data.get(field, '')
                for field in ('correction_note', 'knowledge_note', 'first_step_note')
            ]
            note_was_submitted = 'note' in serializer.validated_data
            if user_state is None and (note_was_submitted or any(legacy_texts)):
                user_state = QuestionUserState.objects.create(
                    user=request.user, question=question,
                )
            note_conflict = False
            time_spent_seconds = serializer.validated_data.get('time_spent_seconds')
            started_at = user_state.active_timing_started_at if user_state else None
            timing_session = None
            timing_key = serializer.validated_data.get('timing_key')
            recovered_timer = False
            if timing_key and not timing_omitted:
                candidate = QuestionTimingSession.objects.filter(
                    user=request.user, question=question, client_key=timing_key).first()
                recovered_timer = bool(candidate and (candidate.recovery or {}).get('protocol') == 2)
                if serializer.validated_data.get('timing_protocol') == 2 and not recovered_timer:
                    raise timing_conflict('timing_round_missing', state=_lock(request.user),
                                          owner=serializer.validated_data.get('timing_owner'))
                if recovered_timer:
                    if serializer.validated_data.get('timing_protocol') != 2:
                        raise timing_conflict('timing_protocol_mismatch', candidate)
                    started_at = candidate.starts_at
                else:
                    timing_session = QuestionTimingSession.objects.select_for_update().filter(
                        user=request.user, question=question, client_key=timing_key,
                        stopped_at__isnull=True).first()
                    if timing_session:
                        started_at = timing_session.starts_at
            if not timing_omitted and not recovered_timer and result in {'correct', 'review'} and user_state and user_state.active_timing_started_at:
                server_elapsed = int((timezone.now() - user_state.active_timing_started_at).total_seconds())
                time_spent_seconds = server_elapsed if 1 <= server_elapsed <= 43200 else None
            if timing_session:
                if result in {'correct', 'review'}:
                    server_elapsed = int((timezone.now() - timing_session.starts_at).total_seconds())
                    time_spent_seconds = server_elapsed if 1 <= server_elapsed <= 43200 else None
                timing_session.stopped_at = timezone.now()
                timing_session.save(update_fields=['stopped_at'])
            state_update_fields = []
            if not timing_omitted and user_state and user_state.active_timing_started_at:
                user_state.active_timing_started_at = None
                state_update_fields.append('active_timing_started_at')
            canonical_note = user_state.note if user_state else ''
            if user_state and (note_was_submitted or any(legacy_texts)):
                expected_version = serializer.validated_data.get('state_version')
                if expected_version is not None and expected_version != user_state.version:
                    note_conflict = True
                else:
                    base_note = serializer.validated_data.get('note') if note_was_submitted else user_state.note
                    canonical_note = merge_note_values(base_note, *legacy_texts)
                    if len(canonical_note) > MAX_QUESTION_NOTE_LENGTH:
                        return Response(
                            {'note': [f'题目笔记不能超过 {MAX_QUESTION_NOTE_LENGTH} 字。']},
                            status=status.HTTP_400_BAD_REQUEST,
                        )
                    if canonical_note != user_state.note:
                        user_state.note = canonical_note
                        user_state.version += 1
                        state_update_fields.extend(['note', 'version'])
            elif user_state:
                canonical_note = user_state.note
            if user_state and state_update_fields:
                user_state.save(update_fields=[*set(state_update_fields), 'updated_at'])
            now = timezone.now()
            training_stage, attempt_round = infer_stage(request.user, question, now)
            attempt_note = (
                serializer.validated_data.get('note')
                if note_conflict and note_was_submitted
                else canonical_note
            )
            omitted_timer = None
            if timing_omitted:
                from .recovery import omit_timing
                omitted_timer = omit_timing(request.user, question, timing_key,
                    serializer.validated_data['timing_owner'], submission_key)
                time_spent_seconds, started_at = None, None
            if recovered_timer:
                from .recovery import finish_timing
                confirmed_seconds = finish_timing(request.user, question, timing_key, serializer.validated_data)
                time_spent_seconds = confirmed_seconds if result in {'correct', 'review'} else None
            attempt = QuestionAttempt.objects.create(
                user=request.user,
                question=question,
                result=result,
                confidence=serializer.validated_data.get('confidence'),
                note=attempt_note,
                time_spent_seconds=time_spent_seconds,
                started_at=started_at,
                outcome=serializer.validated_data.get('outcome', 'unknown'),
                knowledge_level=serializer.validated_data.get('knowledge_level'),
                method_level=serializer.validated_data.get('method_level'),
                execution_level=serializer.validated_data.get('execution_level'),
                used_hint=serializer.validated_data.get('used_hint'),
                viewed_answer=serializer.validated_data.get('viewed_answer'),
                is_independent=serializer.validated_data.get('is_independent'),
                judgement_source=serializer.validated_data.get('judgement_source', 'unknown'),
                training_stage=training_stage,
                attempt_round=attempt_round,
                correction_note='',
                knowledge_note='',
                first_step_note='',
                submission_key=submission_key,
                created_at=now,
            )
            if omitted_timer:
                omitted_timer.recovery = {**omitted_timer.recovery, 'attempt_id': attempt.pk}
                omitted_timer.save(update_fields=['recovery'])
            if recovered_timer:
                completed_timer = QuestionTimingSession.objects.get(user=request.user, question=question, client_key=timing_key)
                completed_timer.recovery = {**completed_timer.recovery, 'attempt_id': attempt.pk, 'time_basis': completed_timer.recovery.get('time_basis', 'foreground_v2')}
                completed_timer.save(update_fields=['recovery'])
            primary_error = serializer.validated_data.get('primary_error')
            QuestionAttemptError.objects.bulk_create([
                QuestionAttemptError(
                    attempt=attempt, code=code, is_primary=code == primary_error,
                )
                for code in serializer.validated_data.get('error_codes', [])
            ])
            update_review_plan(attempt)
            if request_workspace(request) == 'ei' and question.similarity_topic_id:
                canonical_document_ids = {item.pk for item in syllabus_documents().values()}
                topic = QuestionTopic.objects.select_related('document').filter(
                    pk=question.similarity_topic_id, document_id__in=canonical_document_ids,
                ).first()
                if topic and result in {'correct', 'review'}:
                    mastery, _ = TopicMastery.objects.select_for_update().get_or_create(
                        user=request.user, topic=topic,
                    )
                    if result == 'review':
                        grade = 'C'
                    elif mastery.system_grade == 'D':
                        grade = 'C'
                    elif mastery.system_grade == 'C':
                        grade = 'B'
                    elif mastery.system_grade == 'B' and mastery.correct_streak >= 1:
                        grade = 'A'
                    else:
                        grade = mastery.system_grade
                    apply_mastery_grade(mastery, grade, independent=result == 'correct', reviewed=True)
                    mastery.save()
        return Response({
            **attempt_payload(attempt),
            **self._payload(request.user, question),
            'note_conflict': note_conflict,
        }, status=status.HTTP_201_CREATED)

    def delete(self, request, question_uuid):
        question = get_object_or_404(workspace_questions(request), uuid=question_uuid)
        with transaction.atomic():
            latest = QuestionAttempt.objects.select_for_update().filter(
                user=request.user,
                question=question,
            ).order_by('-created_at', '-pk').first()
            if latest is None:
                return Response(
                    {'detail': '没有可以撤销的题目状态变更。'},
                    status=status.HTTP_409_CONFLICT,
                )
            expected_id = request.query_params.get('expected_attempt_id')
            if expected_id is not None and str(latest.pk) != expected_id:
                return Response({'detail': '题目已在其他页面更新，未撤销新的记录。'},
                                status=status.HTTP_409_CONFLICT)
            latest.delete()
            rebuild_review_plan(request.user, question)
            if request_workspace(request) == 'ei':
                rebuild_topic_mastery(request.user, question)
        return Response(self._payload(request.user, question))


class DrillQuestionUserStateView(APIView):
    def post(self, request, question_uuid):
        serializer = QuestionUserStateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        question = get_object_or_404(
            workspace_questions(request), uuid=question_uuid, is_practiceable=True,
        )
        expected_version = serializer.validated_data.pop('version', None)
        with transaction.atomic():
            state, _ = QuestionUserState.objects.select_for_update().get_or_create(
                user=request.user,
                question=question,
            )
            if expected_version is not None and expected_version != state.version:
                return Response({
                    'detail': '该题已在另一个标签页或设备更新，请确认后重试。',
                    'conflict': True,
                    'note': state.note,
                    'is_favorite': state.is_favorite,
                    'review_later': state.review_later,
                    'version': state.version,
                    'updated_at': state.updated_at,
                }, status=status.HTTP_409_CONFLICT)
            update_fields = []
            for field, value in serializer.validated_data.items():
                setattr(state, field, value)
                update_fields.append(field)
            state.version += 1
            state.save(update_fields=[*update_fields, 'version', 'updated_at'])
        return Response({
            'note': state.note,
            'is_favorite': state.is_favorite,
            'review_later': state.review_later,
            'version': state.version,
            'updated_at': state.updated_at,
        })


class DrillQuestionTimingView(APIView):
    def post(self, request, question_uuid):
        serializer = QuestionTimingSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        question = get_object_or_404(workspace_questions(request), uuid=question_uuid)
        now = timezone.now()
        timing_key = serializer.validated_data.get('timing_key')
        if serializer.validated_data.get('protocol') == 2:
            from .recovery import timing_request
            return Response(timing_request(request.user, question, serializer.validated_data))
        if serializer.validated_data['action'] not in ('begin', 'cancel'):
            return Response({'detail': 'protocol=2 is required.'}, status=400)
        if timing_key:
            with transaction.atomic():
                session = QuestionTimingSession.objects.select_for_update().filter(
                    user=request.user, question=question, client_key=timing_key,
                ).first()
                if serializer.validated_data['action'] == 'cancel':
                    if session and session.stopped_at is None:
                        session.stopped_at = now
                        session.save(update_fields=['stopped_at'])
                    starts_at = None
                else:
                    if session is None or session.stopped_at is not None:
                        session, _created = QuestionTimingSession.objects.update_or_create(
                            user=request.user, question=question, client_key=timing_key,
                            defaults={
                                'starts_at': now + datetime.timedelta(seconds=5),
                                'stopped_at': None,
                            },
                        )
                    starts_at = session.starts_at
            return Response({'server_now': now, 'starts_at': starts_at})
        with transaction.atomic():
            state, _created = QuestionUserState.objects.select_for_update().get_or_create(
                user=request.user, question=question,
            )
            if serializer.validated_data['action'] == 'cancel':
                state.active_timing_started_at = None
            elif (
                state.active_timing_started_at is None
                or (now - state.active_timing_started_at).total_seconds() > 43200
            ):
                state.active_timing_started_at = now + datetime.timedelta(seconds=5)
            state.save(update_fields=['active_timing_started_at', 'updated_at'])
        return Response({
            'server_now': now,
            'starts_at': state.active_timing_started_at,
        })


class DrillQuestionMarkerView(APIView):
    def post(self, request, question_uuid):
        serializer = QuestionMarkerSelectionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        question = get_object_or_404(
            workspace_questions(request), uuid=question_uuid, is_practiceable=True,
        )
        requested_codes = serializer.validated_data['codes']
        with transaction.atomic():
            current = QuestionMarker.objects.select_for_update().filter(
                user=request.user, question=question,
            )
            current.exclude(code__in=requested_codes).delete()
            existing = set(current.values_list('code', flat=True))
            QuestionMarker.objects.bulk_create([
                QuestionMarker(user=request.user, question=question, code=code)
                for code in requested_codes if code not in existing
            ])
        return Response({'markers': requested_codes})


class DrillCollectionView(APIView):
    def get(self, request):
        kind = request.query_params.get('kind', 'favorite')
        field = {'favorite': 'is_favorite', 'review_later': 'review_later'}.get(kind)
        if field is None:
            return Response({'detail': 'kind must be favorite or review_later.'}, status=400)
        states = QuestionUserState.objects.filter(
            user=request.user,
            question__is_practiceable=True,
            question__document__workspace=request_workspace(request),
            **{field: True},
        ).order_by('-updated_at', '-pk')
        paginator = PageNumberPagination()
        paginator.page_size = 24
        state_page = paginator.paginate_queryset(states, request)
        question_ids = [state.question_id for state in state_page]
        questions = {
            item.pk: item
            for item in question_progress(
                workspace_questions(request).filter(pk__in=question_ids).select_related(
                    'document', 'similarity_topic',
                ),
                request.user,
            )
        }
        return Response({
            'count': paginator.page.paginator.count,
            'next': paginator.get_next_link(),
            'previous': paginator.get_previous_link(),
            'kind': kind,
            'results': [summary_payload(questions[pk]) for pk in question_ids if pk in questions],
        })


class DrillBookFeelView(APIView):
    def get(self, request):
        documents = QuestionDocument.objects.filter(
            workspace=request_workspace(request),
            questions__is_practiceable=True,
        ).annotate(
            question_count=Count('questions', filter=Q(questions__is_practiceable=True), distinct=True),
            last_practiced_at=Max(
                'questions__attempts__created_at',
                filter=Q(
                    questions__attempts__user=request.user,
                    questions__attempts__result__in=('done', 'correct', 'review'),
                ),
            ),
            recent_attempts=Count(
                'questions__attempts',
                filter=Q(
                    questions__attempts__user=request.user,
                    questions__attempts__result__in=('done', 'correct', 'review'),
                    questions__attempts__created_at__gte=timezone.now() - datetime.timedelta(days=7),
                ),
            ),
        ).distinct()
        today = timezone.localdate()
        books = []
        for document in documents:
            last_date = timezone.localtime(document.last_practiced_at).date() if document.last_practiced_at else None
            days_idle = (today - last_date).days if last_date else None
            books.append({
                'document_id': document.pk,
                'document': document.display_title or document.title,
                'question_count': document.question_count,
                'last_practiced_at': document.last_practiced_at,
                'days_idle': days_idle,
                'feel_score': -days_idle if days_idle is not None else None,
                'recent_attempts': document.recent_attempts,
            })
        books.sort(key=lambda item: (item['feel_score'] is None, item['feel_score'] or 0, item['document']))
        return Response({'books': books})


class DrillInsightView(APIView):
    page_size = 20

    def paginate(self, items, page_number):
        paginator = Paginator(items, self.page_size)
        try:
            page = paginator.page(page_number)
        except (EmptyPage, PageNotAnInteger):
            page = paginator.page(paginator.num_pages)
        return page, {
            'count': paginator.count,
            'page': page.number,
            'page_size': self.page_size,
            'total_pages': paginator.num_pages,
            'next_page': page.next_page_number() if page.has_next() else None,
            'previous_page': page.previous_page_number() if page.has_previous() else None,
        }

    def get(self, request):
        filtered = insight_filtered_querysets(request, request.query_params)
        if isinstance(filtered, Response):
            return filtered
        recent_attempts, saved_notes, document_ids, course_document_ids = filtered
        workspace = request_workspace(request)

        def question_identity(question):
            return {
                'uuid': str(question.uuid),
                'label': question.display_label or question.source_label or f'Question {question.question_order}',
                'document': question.document.display_title or question.document.title,
                'topic': (
                    question.similarity_topic.display_title or question.similarity_topic.title
                ) if question.similarity_topic else 'General',
            }

        question_page, question_pagination = self.paginate(
            recent_attempts, request.query_params.get('questions_page', 1),
        )
        note_page, note_pagination = self.paginate(
            saved_notes, request.query_params.get('notes_page', 1),
        )
        attempt_rows = list(question_page.object_list)
        note_by_question = dict(QuestionUserState.objects.filter(
            user=request.user,
            question_id__in={item.question_id for item in attempt_rows},
        ).values_list('question_id', 'note'))

        marker_counts = {
            row['code']: row['count']
            for row in QuestionMarker.objects.filter(
                user=request.user,
                question__is_practiceable=True,
                question__document__workspace=workspace,
            ).values('code').annotate(count=Count('question', distinct=True))
        }

        return Response({
            'recent_questions': {
                **question_pagination,
                'results': [
                {
                    **question_identity(item.question),
                    'attempt_id': item.pk,
                    'result': item.result,
                    'created_at': item.created_at,
                    'diagnoses': [tag.code for tag in item.error_tags.all()],
                    'note_excerpt': (note_by_question.get(item.question_id) or '')[:160],
                }
                for item in attempt_rows
                ],
            },
            'recent_notes': {
                **note_pagination,
                'results': [{
                    **question_identity(item.question),
                    'note': item.note,
                    'updated_at': item.updated_at,
                    'result': item.latest_result,
                    'primary_error': item.primary_error,
                } for item in note_page.object_list],
            },
            'marker_stats': [
                {'code': code, 'label': label, 'count': marker_counts.get(code, 0)}
                for code, label in QuestionMarker.MARKER_CHOICES
            ],
            'options': {
                'errors': [{'code': code, 'label': label} for code, label in QuestionAttemptError.ERROR_CHOICES],
                'courses': [{'code': code, 'label': label} for code, label, _needles in COURSES if course_document_ids.get(code)],
                'documents': [{'id': pk, 'label': display or title} for pk, title, display in document_ids],
                'topics': [{'id': pk, 'label': display or title} for pk, title, display in QuestionTopic.objects.filter(document__workspace=workspace).values_list('id', 'title', 'display_title').order_by('document_id', 'sort_order')],
            },
        })


def insight_filtered_querysets(request, params):
    workspace = request_workspace(request)
    error_code = params.get('error', '').upper()
    valid_errors = {code for code, _label in QuestionAttemptError.ERROR_CHOICES}
    if error_code and error_code not in valid_errors:
        return Response({'detail': 'Unknown diagnosis code.'}, status=400)

    recent_attempts = QuestionAttempt.objects.filter(
        user=request.user,
        result__in=('done', 'correct', 'review'),
        question__is_practiceable=True,
        question__document__workspace=workspace,
    ).select_related('question__document', 'question__similarity_topic').prefetch_related(
        'error_tags',
    )
    saved_notes = QuestionUserState.objects.filter(
        user=request.user,
        question__is_practiceable=True,
        question__document__workspace=workspace,
    ).exclude(note='').select_related('question__document', 'question__similarity_topic').order_by('-updated_at')

    document = params.get('document', '')
    topic = params.get('topic', '')
    query = params.get('q', '').strip()
    state = params.get('state', '')
    course = params.get('course', '')
    has_note = params.get('has_note', '')
    start = params.get('start', '')
    end = params.get('end', '')
    sort = params.get('sort', 'recent')
    if state not in {'', 'mastered', 'review'} or has_note not in {'', '1', '0'} or sort not in {'recent', 'oldest'}:
        return Response({'detail': 'Invalid Insight filter.'}, status=400)
    try:
        start_date = datetime.date.fromisoformat(start) if start else None
        end_date = datetime.date.fromisoformat(end) if end else None
    except ValueError:
        return Response({'detail': 'Dates must use YYYY-MM-DD.'}, status=400)
    if start_date and end_date and start_date > end_date:
        return Response({'detail': 'Start date must not be after end date.'}, status=400)

    document_ids = list(QuestionDocument.objects.filter(workspace=workspace).values_list('id', 'title', 'display_title'))
    course_document_ids = {
        code: [pk for pk, title, display in document_ids if course_for_title(display or title)[0] == code]
        for code, _label, _needles in COURSES
    }
    if course:
        if course not in course_document_ids:
            return Response({'detail': 'Unknown course.'}, status=400)
        recent_attempts = recent_attempts.filter(question__document_id__in=course_document_ids[course])
        saved_notes = saved_notes.filter(question__document_id__in=course_document_ids[course])
    if document:
        recent_attempts = recent_attempts.filter(question__document_id=document)
        saved_notes = saved_notes.filter(question__document_id=document)
    if topic:
        recent_attempts = recent_attempts.filter(question__similarity_topic_id=topic)
        saved_notes = saved_notes.filter(question__similarity_topic_id=topic)
    if error_code:
        recent_attempts = recent_attempts.filter(error_tags__code=error_code)
        saved_notes = saved_notes.filter(question__attempts__user=request.user, question__attempts__error_tags__code=error_code)
    if query:
        from .search.service import get_plan, hybrid_membership, index_state
        from .search.query import private_matches
        plan = get_plan(query)
        _state, _version, hybrid = index_state(workspace, params)
        if hybrid:
            candidates = hybrid_membership(Question.objects.filter(document__workspace=workspace, is_practiceable=True), plan, workspace).values('pk')
            lookup = Q(question_id__in=Subquery(candidates))
        else:
            lookup = (
                Q(question__display_label__icontains=query) |
                Q(question__source_label__icontains=query) |
                Q(question__document__title__icontains=query) |
                Q(question__document__display_title__icontains=query) |
                Q(question__similarity_topic__title__icontains=query)
            )
        recent_attempts = recent_attempts.filter(lookup)
        note_ids = [pk for pk, note in saved_notes.values_list('pk', 'note').iterator(chunk_size=200)
                    if private_matches(plan, note)]
        saved_notes = saved_notes.filter(lookup | Q(pk__in=note_ids))
    if has_note == '1':
        recent_attempts = recent_attempts.filter(question__user_states__user=request.user).exclude(question__user_states__note='')
    elif has_note == '0':
        recent_attempts = recent_attempts.exclude(question__user_states__user=request.user, question__user_states__note__gt='')
    if state == 'mastered':
        recent_attempts = recent_attempts.filter(result__in=('done', 'correct'))
    elif state == 'review':
        recent_attempts = recent_attempts.filter(result='review')
    if start_date:
        recent_attempts = recent_attempts.filter(created_at__date__gte=start_date)
        saved_notes = saved_notes.filter(updated_at__date__gte=start_date)
    if end_date:
        recent_attempts = recent_attempts.filter(created_at__date__lte=end_date)
        saved_notes = saved_notes.filter(updated_at__date__lte=end_date)

    latest_attempt = QuestionAttempt.objects.filter(
        user=request.user, question_id=OuterRef('question_id'), result__in=('done', 'correct', 'review'),
    ).order_by('-created_at', '-pk')
    latest_primary_error = QuestionAttemptError.objects.filter(
        attempt__user=request.user, attempt__question_id=OuterRef('question_id'), is_primary=True,
    ).order_by('-attempt__created_at', '-attempt_id')
    saved_notes = saved_notes.annotate(
        latest_result=Subquery(latest_attempt.values('result')[:1]),
        primary_error=Subquery(latest_primary_error.values('code')[:1]),
    )
    if state == 'mastered':
        saved_notes = saved_notes.filter(latest_result__in=('done', 'correct'))
    elif state == 'review':
        saved_notes = saved_notes.filter(latest_result='review')
    direction = '' if sort == 'oldest' else '-'
    recent_attempts = recent_attempts.distinct().order_by(f'{direction}created_at', f'{direction}pk')
    saved_notes = saved_notes.distinct().order_by(f'{direction}updated_at', f'{direction}pk')

    return recent_attempts, saved_notes, document_ids, course_document_ids

# Compress this large grid response at transport level, after DRF rendering.
# Query/state semantics stay identical; clients without gzip retain the old body.
@method_decorator(gzip_page, name='dispatch')
class DrillHeatmapView(APIView):
    def get(self, request):
        scope = request.query_params.get('scope', 'past_exam')
        mode = request.query_params.get('mode', 'questions')
        collection = request.query_params.get('collection', '')
        scope_filters = {
            'past_exam': Q(source_category='past_exam'),
            'mock_exam': Q(source_category='mock_exam'),
            'all': Q(),
        }
        if scope not in scope_filters:
            return Response({'detail': 'scope must be past_exam, mock_exam, or all.'}, status=400)
        if mode not in {'topics', 'questions'}:
            return Response({'detail': 'mode must be topics or questions.'}, status=400)
        if collection not in {'', 'selected', 'core_selected'}:
            return Response({'detail': 'collection must be selected or omitted.'}, status=400)
        if collection == 'selected' and request_workspace(request) != 'drill':
            raise Http404
        if collection == 'core_selected' and request_workspace(request) != 'ei':
            raise Http404

        question_queryset = workspace_questions(request).filter(
                scope_filters[scope], is_practiceable=True,
            )
        if collection == 'selected':
            question_queryset = question_queryset.filter(
                Q(answer_source='daguan_answer_guide_pdf') |
                Q(document__relation_type='selected_question_book')
            )
        if collection == 'core_selected':
            question_queryset = filter_collection(question_queryset, request)
        format_statistics = queryset_type_statistics(question_queryset, request.user)
        question_queryset = filter_exam_type(question_queryset, request.query_params)
        questions = list(
            question_queryset.select_related('document', 'similarity_topic').only(
                'id', 'uuid', 'document_id', 'document__title', 'document__display_title',
                'similarity_topic_id', 'similarity_topic__title',
                'similarity_topic__display_title', 'question_order', 'source_label',
                'display_label', 'exam_year', 'exam_variant', 'answer_source',
            ).order_by('document_id', 'question_order')
        )
        attempt_filters = Q(
            question__is_practiceable=True,
            question__document__workspace=request_workspace(request),
        )
        if scope != 'all':
            attempt_filters &= Q(question__source_category=scope)
        if collection == 'selected':
            attempt_filters &= (
                Q(question__answer_source='daguan_answer_guide_pdf') |
                Q(question__document__relation_type='selected_question_book')
            )
        progress = {}
        attempt_filters &= Q(question_id__in=[q.pk for q in questions])
        filtered_attempts = QuestionAttempt.objects.filter(
            attempt_filters, user=request.user,
        )
        for row in filtered_attempts.values(
            'question_id', 'result', 'created_at',
        ).order_by('question_id', '-created_at', '-pk'):
            item = progress.setdefault(row['question_id'], {
                'latest_result': row['result'],
                'latest_created_at': row['created_at'],
                'attempt_count': 0,
            })
            if row['result'] in {'done', 'correct', 'review'}:
                item['attempt_count'] += 1

        mastered_count = sum(
            item['latest_result'] in {'done', 'correct'} for item in progress.values()
        )
        review_count = sum(item['latest_result'] == 'review' for item in progress.values())
        attempted_count = mastered_count + review_count
        timing = filtered_attempts.filter(time_spent_seconds__isnull=False).aggregate(
            timed_attempt_count=Count('id'),
            average_time_seconds=Avg('time_spent_seconds'),
            mastered_average_time_seconds=Avg(
                'time_spent_seconds', filter=Q(result__in=('done', 'correct')),
            ),
            review_average_time_seconds=Avg(
                'time_spent_seconds', filter=Q(result='review'),
            ),
        )
        timing_by_document = {
            row['question__document_id']: row
            for row in filtered_attempts.filter(
                time_spent_seconds__isnull=False,
            ).values('question__document_id').annotate(
                timed_attempt_count=Count('id'),
                average_time_seconds=Avg('time_spent_seconds'),
                mastered_average_time_seconds=Avg(
                    'time_spent_seconds', filter=Q(result__in=('done', 'correct')),
                ),
                review_average_time_seconds=Avg(
                    'time_spent_seconds', filter=Q(result='review'),
                ),
            )
        }

        def rounded(value):
            return round(value) if value is not None else None

        topic_metadata = {}
        from drill_sources.models import SourceQuestionAnchor
        source_indexed_ids = set(SourceQuestionAnchor.objects.filter(
            question__document__workspace=request_workspace(request),
        ).values_list('question_id', flat=True))
        if mode == 'topics' and questions:
            document_ids = {question.document_id for question in questions}
            topic_metadata = {
                row['id']: row
                for row in QuestionTopic.objects.filter(
                    document_id__in=document_ids,
                ).values('id', 'parent_id', 'title', 'display_title')
            }

        def topic_path(topic_id):
            result = []
            visited = set()
            while topic_id and topic_id not in visited:
                visited.add(topic_id)
                item = topic_metadata.get(topic_id)
                if item is None:
                    break
                result.append(item['display_title'] or item['title'])
                topic_id = item['parent_id']
            return ' / '.join(reversed(result)) or 'General'

        groups = []
        current = None
        unique_topic_ids = set()
        for question in questions:
            if current is None or current['document_id'] != question.document_id:
                current = {
                    'document_id': question.document_id,
                    'document': question.document.display_title or question.document.title,
                    'source_category': scope,
                    'questions': [],
                    'topics': [],
                    '_topics_by_id': {},
                    '_attempted_count': 0,
                    '_mastered_count': 0,
                    '_review_count': 0,
                }
                groups.append(current)
            question_progress_item = progress.get(question.pk, {
                'latest_result': None,
                'latest_created_at': None,
                'attempt_count': 0,
            })
            latest_result = question_progress_item['latest_result']
            review_overdue = bool(
                latest_result == 'review'
                and question_progress_item['latest_created_at']
                and question_progress_item['latest_created_at'] <= timezone.now() - datetime.timedelta(days=5)
            )
            attempt_count = question_progress_item['attempt_count']
            state = (
                'review' if latest_result == 'review'
                else 'mastered' if latest_result in {'done', 'correct'}
                else 'unattempted'
            )
            if state != 'unattempted':
                current['_attempted_count'] += 1
            if state == 'mastered':
                current['_mastered_count'] += 1
            elif state == 'review':
                current['_review_count'] += 1
            if mode == 'questions':
                current['questions'].append({
                    'question_type': question.final_question_type,
                    'type_group': type_group(question.final_question_type),
                    'uuid': str(question.uuid),
                    'source_indexed': question.pk in source_indexed_ids,
                    'order': question.question_order,
                    'label': question.display_label or question.source_label,
                    'topic': (
                        question.similarity_topic.display_title or question.similarity_topic.title
                    ) if question.similarity_topic else '',
                    'year': question.exam_year,
                    'variant': question.exam_variant,
                    'attempt_count': attempt_count,
                    'latest_result': latest_result,
                    'review_overdue': review_overdue,
                    'state': state,
                })
            topic = question.similarity_topic
            topic_id = topic.pk if topic else None
            unique_topic_ids.add(topic_id)
            if mode != 'topics':
                continue
            topic_cell = current['_topics_by_id'].get(topic_id)
            if topic_cell is None:
                topic_cell = {
                    'topic_id': topic_id,
                    'topic': (topic.display_title or topic.title) if topic else 'General',
                    'path': topic_path(topic_id),
                    'question_count': 0,
                    'attempted_question_count': 0,
                    'mastered_question_count': 0,
                    'review_question_count': 0,
                    'overdue_review_question_count': 0,
                    'attempt_count': 0,
                }
                current['_topics_by_id'][topic_id] = topic_cell
                current['topics'].append(topic_cell)
            topic_cell['question_count'] += 1
            topic_cell['attempt_count'] += attempt_count
            if state != 'unattempted':
                topic_cell['attempted_question_count'] += 1
            if state == 'mastered':
                topic_cell['mastered_question_count'] += 1
            elif state == 'review':
                topic_cell['review_question_count'] += 1
                if review_overdue:
                    topic_cell['overdue_review_question_count'] += 1

        for group in groups:
            group.pop('_topics_by_id', None)
            group_timing = timing_by_document.get(group['document_id'], {})
            group_attempted = group.pop('_attempted_count')
            group_mastered = group.pop('_mastered_count')
            group_review = group.pop('_review_count')
            group['statistics'] = {
                'attempted_question_count': group_attempted,
                'mastered_question_count': group_mastered,
                'review_question_count': group_review,
                'coverage_percent': round(group_attempted * 100 / max(1, len(group['questions']) or sum(
                    topic['question_count'] for topic in group['topics']
                )), 1),
                'master_rate_percent': round(group_mastered * 100 / group_attempted, 1) if group_attempted else None,
                'timed_attempt_count': group_timing.get('timed_attempt_count', 0),
                'average_time_seconds': rounded(group_timing.get('average_time_seconds')),
                'mastered_average_time_seconds': rounded(group_timing.get('mastered_average_time_seconds')),
                'review_average_time_seconds': rounded(group_timing.get('review_average_time_seconds')),
            }
            for topic_cell in group['topics']:
                total = topic_cell['question_count']
                attempted = topic_cell['attempted_question_count']
                topic_cell['coverage_percent'] = round(attempted * 100 / total)
                topic_cell['intensity'] = (
                    0 if attempted == 0 else min(4, max(1, (attempted * 4 + total - 1) // total))
                )
                topic_cell['state'] = (
                    'overdue' if topic_cell['overdue_review_question_count']
                    else 'review' if topic_cell['review_question_count']
                    else 'mastered' if attempted == total
                    else 'progress' if attempted
                    else 'unattempted'
                )
        extra = {}
        if collection == 'core_selected':
            from .core_selected import manifest as core_manifest, COURSES
            core_data = core_manifest()
            records = {q['uuid']: q for q in core_data['questions']}
            titles = {b['key']: b['title'] for b in core_data['buckets']}
            for group in groups:
                for item in group['questions']:
                    row = records[item['uuid']]
                    item.update(course=row['course'], core_topic=titles[row['bucket']])
            visible = [item for group in groups for item in group['questions']]
            extra = {'curation_total':len(records),
                     'quality_notice':'题答已具备不等于逐题复核通过；重要性、题干/图与答案完整性正在单独复核。',
                     'courses':[{'key':key,'title':title,
                         'total':sum(r['course']==key for r in records.values()),
                         'visible':sum(q['course']==key for q in visible)} for key,title,_module in COURSES]}
        return Response({
            **extra,
            'type_statistics': format_statistics,
            'mode': mode,
            'question_count': len(questions),
            'topic_count': len(unique_topic_ids),
            'statistics': {
                'attempted_question_count': attempted_count,
                'mastered_question_count': mastered_count,
                'review_question_count': review_count,
                'master_rate_percent': round(mastered_count * 100 / attempted_count, 1) if attempted_count else None,
                'timed_attempt_count': timing['timed_attempt_count'],
                'average_time_seconds': rounded(timing['average_time_seconds']),
                'mastered_average_time_seconds': rounded(timing['mastered_average_time_seconds']),
                'review_average_time_seconds': rounded(timing['review_average_time_seconds']),
            },
            'groups': groups,
            'levels': [0, 1, 2, 3, 4],
        })


class DrillActivityHeatmapView(APIView):
    """Return a compact, user-scoped GitHub-style activity calendar."""

    @staticmethod
    def activity_level(count):
        # Fixed bands keep colors comparable between the all-books view and each book.
        for level, minimum in reversed(tuple(enumerate((0, 1, 2, 3, 4, 6, 9, 13, 20)))):
            if count >= minimum:
                return level
        return 0

    def get(self, request):
        workspace = request_workspace(request)
        today = timezone.localdate()
        calendar_start = datetime.date(today.year, 7, 20)
        calendar_end = datetime.date(today.year, 12, 19)
        current_timezone = timezone.get_current_timezone()
        range_start = timezone.make_aware(
            datetime.datetime.combine(calendar_start, datetime.time.min), current_timezone,
        )
        range_end = timezone.make_aware(
            datetime.datetime.combine(
                min(today, calendar_end) + datetime.timedelta(days=1), datetime.time.min,
            ),
            current_timezone,
        )
        documents = list(
            QuestionDocument.objects.filter(workspace=workspace)
            .values('id', 'title', 'display_title')
            .order_by('id')
        )
        rows = QuestionAttempt.objects.filter(
            user=request.user,
            question__document__workspace=workspace,
            result__in=('done', 'correct', 'review'),
            created_at__gte=range_start,
            created_at__lt=range_end,
        ).annotate(
            activity_date=TruncDate('created_at', tzinfo=current_timezone),
        ).values(
            'activity_date', 'question__document_id',
        ).annotate(
            count=Count('id'),
        ).order_by()

        overall_counts = {}
        book_counts = {}
        for row in rows:
            day = row['activity_date']
            count = row['count']
            overall_counts[day] = overall_counts.get(day, 0) + count
            book_counts.setdefault(row['question__document_id'], {})[day] = count

        def calendar(counts):
            days = []
            total = 0
            active_days = 0
            maximum = 0
            for offset in range((calendar_end - calendar_start).days + 1):
                day = calendar_start + datetime.timedelta(days=offset)
                count = counts.get(day, 0)
                total += count
                active_days += int(count > 0)
                maximum = max(maximum, count)
                days.append({
                    'date': day.isoformat(),
                    'count': count,
                    'level': self.activity_level(count),
                    'is_future': day > today,
                })
            return {
                'total_attempts': total,
                'active_days': active_days,
                'max_daily_count': maximum,
                'days': days,
            }

        return Response({
            'start_date': calendar_start.isoformat(),
            'end_date': calendar_end.isoformat(),
            'today': today.isoformat(),
            'levels': list(range(9)),
            'overall': calendar(overall_counts),
            'books': [
                {
                    'document_id': document['id'],
                    'document': document['display_title'] or document['title'],
                    **calendar(book_counts.get(document['id'], {})),
                }
                for document in documents
            ],
        })


class DrillProgressView(APIView):
    def get(self, request):
        workspace = request_workspace(request)
        attempts = QuestionAttempt.objects.filter(
            user=request.user,
            question__document__workspace=workspace,
        )
        aggregate = attempts.aggregate(
            total_attempts=Count('id', filter=Q(result__in=('done', 'correct', 'review'))),
            attempted_questions=Count(
                'question',
                filter=Q(
                    result__in=('done', 'correct', 'review'),
                    question__is_practiceable=True,
                ),
                distinct=True,
            ),
            correct_attempts=Count('id', filter=Q(result='correct')),
            review_attempts=Count('id', filter=Q(result='review')),
            past_exam_questions=Count(
                'question',
                filter=Q(
                    result__in=('done', 'correct', 'review'),
                    question__source_category='past_exam',
                    question__is_practiceable=True,
                ),
                distinct=True,
            ),
        )
        aggregate['question_count'] = Question.objects.filter(
            document__workspace=workspace, is_practiceable=True,
        ).count()
        aggregate['past_exam_count'] = Question.objects.filter(
            document__workspace=workspace,
            source_category='past_exam', is_practiceable=True,
        ).count()
        return Response(aggregate)


class DrillAssetView(APIView):
    def head(self, request, asset_id):
        return self.get(request, asset_id)

    def get(self, request, asset_id):
        assets = QuestionAsset.objects.filter(
            question__document__workspace=request_workspace(request),
        )
        # Ordinary image loads retain one query. Conditional requests and HEAD
        # read only metadata first, avoiding transfer of PostgreSQL bytea/TOAST
        # data when no response body is needed. Authorization precedes ETag use.
        metadata_only = request.method == 'HEAD' or bool(request.headers.get('If-None-Match'))
        fields = ('mime_type', 'sha256') if metadata_only else ('image_data', 'mime_type', 'sha256')
        if request.method == 'HEAD':
            assets = assets.annotate(image_length=Length('image_data'))
        asset = get_object_or_404(assets.only(*fields), pk=asset_id)
        etag = f'"{asset.sha256}"'
        candidates = parse_etags(request.headers.get('If-None-Match', ''))
        if '*' in candidates or etag in [value.removeprefix('W/') for value in candidates]:
            response = HttpResponseNotModified()
        elif request.method == 'HEAD':
            response = HttpResponse(content_type=asset.mime_type)
            response['Content-Length'] = str(asset.image_length)
        else:
            if metadata_only:
                # Revalidate workspace and fetch bytes and their version together:
                # a re-render or reassignment can happen after the metadata query.
                asset = get_object_or_404(assets.only('image_data', 'mime_type', 'sha256'), pk=asset_id)
                etag = f'"{asset.sha256}"'
            response = HttpResponse(bytes(asset.image_data), content_type=asset.mime_type)
        response['ETag'] = etag
        response['Cache-Control'] = 'private, max-age=31536000, immutable'
        response['X-Content-Type-Options'] = 'nosniff'
        return response
