"""Agent-delivered ordered collections, reusing immutable paper membership and Practice."""
import datetime
import uuid
from django.contrib.auth import get_user_model
from django.db import transaction
from django.db.models import Count, OuterRef, Subquery
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework.response import Response
from rest_framework.views import APIView
from .models import (
    ExamBlueprint, ExamBlueprintSection, ExamPaper, ExamPaperItem,
    Question, QuestionAttempt, QuestionRevision, QuestionUserState,
)
from .views import request_workspace

@transaction.atomic
def push_special_practice(*, user, workspace, key, title, question_uuids, description=''):
    if workspace not in ('drill', 'ei'):
        raise ValueError('workspace must be drill or ei')
    if not key or len(key)>120 or not title.strip() or len(title)>160 or len(description)>4000:
        raise ValueError('Invalid key/title/description')
    if not isinstance(question_uuids,list) or not 1<=len(question_uuids)<=1000:
        raise ValueError('Provide 1–1000 ordered question UUIDs')
    ids=[str(uuid.UUID(str(value))) for value in question_uuids]
    if len(set(ids))!=len(ids):
        raise ValueError('Duplicate question UUIDs are not allowed')
    # Serialize idempotent pushes for one owner, including concurrent Agent runs.
    get_user_model().objects.select_for_update().get(pk=user.pk)
    code=f'special-practice-{workspace}-v1'
    existing=ExamPaper.objects.filter(user=user,blueprint__code=code,generation_options__special_practice__key=key).first()
    if existing:
        meta=existing.generation_options['special_practice']
        old=[str(v) for v in existing.items.order_by('position').values_list('question__uuid',flat=True)]
        if old!=ids or meta['title']!=title or meta.get('description','')!=description:
            raise ValueError('This key already exists with different content; use a new key')
        return existing,False
    questions={str(q.uuid):q for q in Question.objects.filter(uuid__in=ids,document__workspace=workspace,is_practiceable=True).select_related('document')}
    if len(questions)!=len(ids):
        raise ValueError('Some question UUIDs are missing, non-practiceable or belong to another workspace')
    blueprint,_=ExamBlueprint.objects.get_or_create(code=code,defaults=dict(title='专练模式',subject='ei' if workspace=='ei' else 'math2',mode='weak',version=30000,duration_minutes=0,total_score=0,cooldown_days=0,is_active=False))
    sections={}
    for q in questions.values():
        if q.question_type not in sections:
            section,_=ExamBlueprintSection.objects.get_or_create(blueprint=blueprint,question_type=q.question_type,defaults=dict(order=[value for value,_ in Question.QUESTION_TYPE_CHOICES].index(q.question_type)+1,title=q.get_question_type_display(),question_count=0,score_per_question=0))
            sections[q.question_type]=section
    paper=ExamPaper.objects.create(user=user,blueprint=blueprint,seed=0,mode='weak',generation_options={'special_practice':dict(key=key,title=title,description=description,source='agent')})
    ExamPaperItem.objects.bulk_create([ExamPaperItem(paper=paper,section=sections[questions[value].question_type],question=questions[value],question_revision=QuestionRevision.capture(questions[value]),position=i+1,score=0,selected_fingerprint=questions[value].fingerprint) for i,value in enumerate(ids)])
    return paper,True

def _latest_attempt_map(user, question_ids):
    if not question_ids:
        return {}
    latest_by_qid = {}
    rows = QuestionAttempt.objects.filter(
        user=user, question_id__in=question_ids,
    ).order_by('question_id', '-created_at', '-pk').values('question_id', 'result', 'created_at')
    for row in rows:
        qid = row['question_id']
        if qid not in latest_by_qid:
            latest_by_qid[qid] = row
    return latest_by_qid


def _attempt_state(attempt_row, cutoff):
    if not attempt_row:
        return 'unattempted', False
    result = attempt_row['result']
    if result in ('done', 'correct'):
        return 'mastered', False
    if result == 'review':
        return 'review', bool(attempt_row['created_at'] and attempt_row['created_at'] <= cutoff)
    return 'unattempted', False


class SpecialPracticeView(APIView):
    def get(self, request):
        workspace = request_workspace(request)
        papers = list(
            ExamPaper.objects.filter(
                user=request.user,
                blueprint__code=f'special-practice-{workspace}-v1',
            ).order_by('-created_at', '-pk')[:100]
        )
        paper_ids = [p.pk for p in papers]
        items_by_paper = {pid: [] for pid in paper_ids}
        all_qids = set()
        if paper_ids:
            for row in ExamPaperItem.objects.filter(
                paper_id__in=paper_ids,
            ).order_by('paper_id', 'position').values('paper_id', 'pk', 'question_id', 'question__uuid'):
                items_by_paper[row['paper_id']].append(row)
                all_qids.add(row['question_id'])
        latest_map = _latest_attempt_map(request.user, all_qids)
        cutoff = timezone.now() - datetime.timedelta(days=5)
        results = []
        for p in papers:
            meta = (p.generation_options or {}).get('special_practice') or {}
            rows = items_by_paper.get(p.pk, [])
            attempted = mastered = review = 0
            next_unmastered = None
            for row in rows:
                state, _ = _attempt_state(latest_map.get(row['question_id']), cutoff)
                if state == 'mastered':
                    attempted += 1
                    mastered += 1
                elif state == 'review':
                    attempted += 1
                    review += 1
                    if next_unmastered is None:
                        next_unmastered = str(row['question__uuid'])
                else:
                    if next_unmastered is None:
                        next_unmastered = str(row['question__uuid'])
            first_row = rows[0] if rows else None
            results.append(dict(
                uuid=str(p.uuid),
                key=meta.get('key', ''),
                title=meta.get('title', ''),
                description=meta.get('description', ''),
                source=meta.get('source', 'agent'),
                created_at=p.created_at,
                question_count=len(rows),
                attempted_count=attempted,
                mastered_count=mastered,
                review_count=review,
                first_question=str(first_row['question__uuid']) if first_row else None,
                first_item=first_row['pk'] if first_row else None,
                next_unmastered_question=next_unmastered or (str(first_row['question__uuid']) if first_row else None),
            ))
        return Response({'results': results})


class SpecialPracticeDetailView(APIView):
    def get(self, request, paper_uuid):
        workspace = request_workspace(request)
        paper = get_object_or_404(
            ExamPaper,
            user=request.user,
            uuid=paper_uuid,
            blueprint__code=f'special-practice-{workspace}-v1',
        )
        items = list(
            ExamPaperItem.objects.filter(
                paper=paper,
                question__document__workspace=workspace,
            ).select_related(
                'question', 'question__document', 'question__similarity_topic',
            ).order_by('position')
        )
        qids = [item.question_id for item in items]
        latest_map = _latest_attempt_map(request.user, qids)
        state_map = {
            st.question_id: st
            for st in QuestionUserState.objects.filter(user=request.user, question_id__in=qids)
        }
        cutoff = timezone.now() - datetime.timedelta(days=5)
        attempted = mastered = review = 0
        next_unmastered = None
        items_payload = []
        for item in items:
            q = item.question
            state, overdue = _attempt_state(latest_map.get(q.pk), cutoff)
            if state == 'mastered':
                attempted += 1
                mastered += 1
            elif state == 'review':
                attempted += 1
                review += 1
                if next_unmastered is None:
                    next_unmastered = str(q.uuid)
            else:
                if next_unmastered is None:
                    next_unmastered = str(q.uuid)
            st = state_map.get(q.pk)
            topic = q.similarity_topic
            items_payload.append({
                'position': item.position,
                'question_id': q.pk,
                'question_uuid': str(q.uuid),
                'label': q.display_label or q.source_label or f'#{item.position}',
                'document': q.document.display_title or q.document.title,
                'topic': (topic.display_title or topic.title) if topic else '',
                'question_type': q.question_type,
                'state': state,
                'review_overdue': overdue,
                'is_favorite': bool(st.is_favorite) if st else False,
                'review_later': bool(st.review_later) if st else False,
            })
        meta = (paper.generation_options or {}).get('special_practice') or {}
        first_uuid = items_payload[0]['question_uuid'] if items_payload else None
        return Response({
            'uuid': str(paper.uuid),
            'key': meta.get('key', ''),
            'title': meta.get('title', ''),
            'description': meta.get('description', ''),
            'source': meta.get('source', 'agent'),
            'created_at': paper.created_at,
            'question_count': len(items_payload),
            'attempted_count': attempted,
            'mastered_count': mastered,
            'review_count': review,
            'first_question': first_uuid,
            'next_unmastered_question': next_unmastered or first_uuid,
            'items': items_payload,
        })
