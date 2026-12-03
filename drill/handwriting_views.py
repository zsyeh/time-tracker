import base64
import hashlib
import re

from django.db.models import Q
from django.http import HttpResponse
from django.shortcuts import get_object_or_404
from django.utils.dateparse import parse_datetime
from rest_framework import status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import ExamPaper, ExamPaperItem, Question, QuestionHandwriting
from .views import request_workspace


MAX_HANDWRITING_BLOB_BYTES = 10 * 1024 * 1024  # 10 MiB per blob
SLOT_RE = re.compile(r'^[a-zA-Z0-9_-]{1,32}$')
CONTEXT_KEY_RE = re.compile(r'^[a-zA-Z0-9_:-]{0,64}$')


def _clean_slot(raw):
    val = str(raw or 'overlay').strip()
    if not val or not SLOT_RE.match(val):
        return None
    return val


def _clean_context_key(raw):
    val = str(raw or '').strip()
    if not CONTEXT_KEY_RE.match(val):
        return None
    return val


def _safe_int(raw, default=0, *, minimum=0, maximum=100_000):
    try:
        val = int(raw)
    except (TypeError, ValueError):
        return default
    return max(minimum, min(maximum, val))


def _decode_b64(raw):
    if not raw:
        return b''
    if isinstance(raw, bytes):
        return raw
    try:
        return base64.b64decode(str(raw), validate=True)
    except Exception:
        return None


def _handwriting_meta(hw):
    has_preview = bool(hw.preview_png)
    return {
        'id': hw.pk,
        'question_uuid': str(hw.question.uuid),
        'workspace': hw.workspace,
        'paper_uuid': str(hw.paper.uuid) if hw.paper_id else None,
        'context_key': hw.context_key,
        'slot': hw.slot,
        'stroke_count': hw.stroke_count,
        'preview_width': hw.preview_width,
        'preview_height': hw.preview_height,
        'has_preview': has_preview,
        'preview_url': f'/api/drill/handwriting/{hw.pk}/preview.png?v={hw.content_sha256[:16]}' if has_preview else None,
        'content_sha256': hw.content_sha256,
        'client_updated_at': hw.client_updated_at.isoformat() if hw.client_updated_at else None,
        'updated_at': hw.updated_at.isoformat() if hw.updated_at else None,
    }


class DrillQuestionHandwritingView(APIView):
    parser_classes = (MultiPartParser, FormParser, JSONParser)

    def _get_question(self, request, question_uuid):
        ws = request_workspace(request)
        return get_object_or_404(
            Question.objects.select_related('document'),
            uuid=question_uuid,
            document__workspace=ws,
        )

    def get(self, request, question_uuid):
        question = self._get_question(request, question_uuid)
        qs = QuestionHandwriting.objects.filter(
            user=request.user,
            question=question,
        ).select_related('question', 'paper').order_by('context_key', 'slot')
        context_key = request.query_params.get('context_key')
        if context_key is not None:
            cleaned = _clean_context_key(context_key)
            if cleaned is None:
                return Response({'detail': 'Invalid context_key.'}, status=status.HTTP_400_BAD_REQUEST)
            qs = qs.filter(context_key=cleaned)
        return Response({
            'question_uuid': str(question.uuid),
            'results': [_handwriting_meta(hw) for hw in qs],
        })

    def put(self, request, question_uuid):
        question = self._get_question(request, question_uuid)
        slot = _clean_slot(request.data.get('slot', 'overlay'))
        if slot is None:
            return Response({'detail': 'Invalid slot.'}, status=status.HTTP_400_BAD_REQUEST)

        context_key = _clean_context_key(request.data.get('context_key', ''))
        if context_key is None:
            return Response({'detail': 'Invalid context_key.'}, status=status.HTTP_400_BAD_REQUEST)

        paper = None
        paper_uuid = str(request.data.get('paper_uuid') or '').strip()
        if paper_uuid:
            paper = ExamPaper.objects.filter(user=request.user, uuid=paper_uuid).first()
            if paper is None:
                return Response({'detail': 'Exam paper not found.'}, status=status.HTTP_404_NOT_FOUND)
            if not context_key:
                context_key = f'paper:{paper.uuid}'

        # Extract binary payloads from multipart files or JSON base64 fields.
        if 'drawing_data' in request.FILES:
            drawing_bytes = request.FILES['drawing_data'].read(MAX_HANDWRITING_BLOB_BYTES + 1)
        elif 'drawing_b64' in request.data:
            drawing_bytes = _decode_b64(request.data.get('drawing_b64'))
            if drawing_bytes is None:
                return Response({'detail': 'Invalid base64 drawing_b64.'}, status=status.HTTP_400_BAD_REQUEST)
        else:
            drawing_bytes = b''

        if 'preview_png' in request.FILES:
            preview_bytes = request.FILES['preview_png'].read(MAX_HANDWRITING_BLOB_BYTES + 1)
        elif 'preview_png_b64' in request.data:
            preview_bytes = _decode_b64(request.data.get('preview_png_b64'))
            if preview_bytes is None:
                return Response({'detail': 'Invalid base64 preview_png_b64.'}, status=status.HTTP_400_BAD_REQUEST)
        else:
            preview_bytes = b''

        if len(drawing_bytes) > MAX_HANDWRITING_BLOB_BYTES or len(preview_bytes) > MAX_HANDWRITING_BLOB_BYTES:
            return Response({'detail': 'Handwriting payload exceeds 10 MiB limit.'}, status=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE)

        stroke_count = _safe_int(request.data.get('stroke_count'), default=0, minimum=0, maximum=1_000_000)
        preview_width = _safe_int(request.data.get('preview_width'), default=0, minimum=0, maximum=32768)
        preview_height = _safe_int(request.data.get('preview_height'), default=0, minimum=0, maximum=32768)

        # Erased / empty canvas clears the stored handwriting cleanly.
        if stroke_count == 0 and not drawing_bytes and not preview_bytes:
            deleted, _ = QuestionHandwriting.objects.filter(
                user=request.user,
                question=question,
                context_key=context_key,
                slot=slot,
            ).delete()
            return Response({
                'status': 'deleted' if deleted else 'noop',
                'question_uuid': str(question.uuid),
                'context_key': context_key,
                'slot': slot,
                'stroke_count': 0,
            })

        hasher = hashlib.sha256()
        hasher.update(drawing_bytes)
        hasher.update(b'|')
        hasher.update(preview_bytes)
        digest = hasher.hexdigest()

        client_updated_raw = request.data.get('client_updated_at')
        client_updated_at = parse_datetime(str(client_updated_raw)) if client_updated_raw else None

        existing = QuestionHandwriting.objects.filter(
            user=request.user,
            question=question,
            context_key=context_key,
            slot=slot,
        ).select_related('question', 'paper').first()

        if existing is not None and existing.content_sha256 == digest and existing.paper_id == (paper.pk if paper else None):
            return Response({
                'status': 'unchanged',
                **_handwriting_meta(existing),
            })

        hw, created = QuestionHandwriting.objects.update_or_create(
            user=request.user,
            question=question,
            context_key=context_key,
            slot=slot,
            defaults={
                'workspace': question.document.workspace,
                'paper': paper,
                'drawing_data': drawing_bytes,
                'preview_png': preview_bytes,
                'preview_width': preview_width,
                'preview_height': preview_height,
                'stroke_count': stroke_count,
                'content_sha256': digest,
                'client_updated_at': client_updated_at,
            },
        )
        hw.question = question
        hw.paper = paper
        return Response(
            {
                'status': 'created' if created else 'updated',
                **_handwriting_meta(hw),
            },
            status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
        )

    def delete(self, request, question_uuid):
        question = self._get_question(request, question_uuid)
        qs = QuestionHandwriting.objects.filter(user=request.user, question=question)
        slot = request.query_params.get('slot')
        if slot is not None:
            cleaned_slot = _clean_slot(slot)
            if cleaned_slot is None:
                return Response({'detail': 'Invalid slot.'}, status=status.HTTP_400_BAD_REQUEST)
            qs = qs.filter(slot=cleaned_slot)
        context_key = request.query_params.get('context_key')
        if context_key is not None:
            cleaned_ctx = _clean_context_key(context_key)
            if cleaned_ctx is None:
                return Response({'detail': 'Invalid context_key.'}, status=status.HTTP_400_BAD_REQUEST)
            qs = qs.filter(context_key=cleaned_ctx)
        deleted, _ = qs.delete()
        return Response({'deleted': deleted})


class DrillHandwritingPreviewView(APIView):
    def get(self, request, handwriting_id):
        qs = QuestionHandwriting.objects.only('id', 'user_id', 'preview_png', 'content_sha256')
        if not request.user.is_staff:
            qs = qs.filter(user=request.user)
        hw = get_object_or_404(qs, pk=handwriting_id)
        if not hw.preview_png:
            return Response({'detail': 'Preview image not available.'}, status=status.HTTP_404_NOT_FOUND)
        etag = f'"{hw.content_sha256[:24]}"' if hw.content_sha256 else None
        if etag and request.headers.get('If-None-Match') == etag:
            return HttpResponse(status=304)
        response = HttpResponse(bytes(hw.preview_png), content_type='image/png')
        response['Cache-Control'] = 'private, max-age=60'
        if etag:
            response['ETag'] = etag
        return response


class DrillRecentHandwritingListView(APIView):
    """Lists recent handwriting entries for the current user across all questions/papers."""

    def get(self, request):
        ws = request.query_params.get('workspace')
        qs = QuestionHandwriting.objects.filter(user=request.user).select_related(
            'question', 'question__document', 'question__topic', 'paper',
        )
        if ws in ('drill', 'ei'):
            qs = qs.filter(workspace=ws)
        since_raw = request.query_params.get('since')
        if since_raw:
            since_dt = parse_datetime(since_raw)
            if since_dt is not None:
                qs = qs.filter(updated_at__gte=since_dt)
        limit = _safe_int(request.query_params.get('limit'), default=50, minimum=1, maximum=200)
        rows = list(qs.order_by('-updated_at', '-pk')[:limit])
        results = []
        for hw in rows:
            q = hw.question
            item = _handwriting_meta(hw)
            item['label'] = q.display_label or q.source_label or str(q.uuid)[:8]
            item['document'] = q.document.title if q.document_id else ''
            item['topic'] = q.topic.title if q.topic_id else ''
            results.append(item)
        return Response({'count': len(results), 'results': results})


class DrillPaperHandwritingListView(APIView):
    """Single-request exam grading manifest: returns paper items + synced handwriting previews."""

    def get(self, request, paper_uuid):
        ws = request_workspace(request)
        subject = 'ei' if ws == 'ei' else 'math2'
        paper = get_object_or_404(
            ExamPaper.objects.select_related('blueprint'),
            uuid=paper_uuid,
            user=request.user,
            blueprint__subject=subject,
        )
        items = list(
            ExamPaperItem.objects.filter(paper=paper)
            .select_related('section', 'question', 'question_revision')
            .order_by('position')
        )
        question_ids = [item.question_id for item in items]
        paper_ctx = f'paper:{paper.uuid}'
        hw_rows = list(
            QuestionHandwriting.objects.filter(
                user=request.user,
                question_id__in=question_ids,
            ).filter(
                Q(paper=paper) | Q(context_key=paper_ctx) | Q(context_key='')
            ).select_related('question', 'paper').order_by('context_key', 'slot')
        )
        by_question = {}
        for hw in hw_rows:
            by_question.setdefault(hw.question_id, []).append(_handwriting_meta(hw))

        manifest_items = []
        for item in items:
            rev = item.question_revision
            manifest_items.append({
                'position': item.position,
                'question_uuid': str(item.question.uuid),
                'label': f'Question {item.position:02d}',
                'source_label': rev.source_label,
                'document': rev.document_title,
                'topic': rev.topic_title,
                'question_type': rev.question_type,
                'score': float(item.score),
                'user_answer': item.user_answer,
                'result': item.result,
                'handwritings': by_question.get(item.question_id, []),
            })

        return Response({
            'paper_uuid': str(paper.uuid),
            'title': paper.blueprint.title,
            'workspace': ws,
            'status': paper.status,
            'duration_minutes': paper.blueprint.duration_minutes,
            'started_at': paper.started_at.isoformat() if paper.started_at else None,
            'completed_at': paper.completed_at.isoformat() if paper.completed_at else None,
            'item_count': len(manifest_items),
            'items': manifest_items,
        })
