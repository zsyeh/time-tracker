import hashlib
import json
import secrets
import uuid as uuid_lib

import datetime

from django.conf import settings
from django.db import models, transaction
from django.utils import timezone


class QuestionDocument(models.Model):
    """One imported source book. Its content is shared by every account."""

    WORKSPACE_CHOICES = [
        ('drill', 'Mathematics drill'),
        ('ei', 'Electronic information'),
    ]

    source_id = models.PositiveBigIntegerField(unique=True)
    workspace = models.CharField(
        max_length=16,
        choices=WORKSPACE_CHOICES,
        default='drill',
        db_index=True,
    )
    filename = models.TextField()
    title = models.CharField(max_length=240)
    display_title = models.CharField(max_length=240, blank=True)
    author = models.CharField(max_length=240, blank=True)
    attribution = models.CharField(max_length=500, blank=True)
    sha256 = models.CharField(max_length=64, unique=True)
    page_count = models.PositiveIntegerField()
    parser_strategy = models.CharField(max_length=64, blank=True)
    relation_type = models.CharField(max_length=32, blank=True)
    imported_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ('source_id',)

    def __str__(self):
        return self.title


class QuestionTopic(models.Model):
    """Imported knowledge hierarchy used to select comparable questions."""

    source_id = models.PositiveBigIntegerField(unique=True)
    document = models.ForeignKey(
        QuestionDocument,
        on_delete=models.CASCADE,
        related_name='topics',
    )
    parent = models.ForeignKey(
        'self',
        null=True,
        blank=True,
        on_delete=models.CASCADE,
        related_name='children',
    )
    title = models.TextField()
    display_title = models.TextField(blank=True)
    normalized_title = models.TextField(blank=True)
    level = models.PositiveSmallIntegerField()
    sort_order = models.PositiveIntegerField()
    syllabus_requirement = models.CharField(
        max_length=16,
        choices=[
            ('unspecified', 'Not classified'),
            ('master', 'Master'),
            ('understand', 'Understand'),
            ('know', 'Know'),
        ],
        default='unspecified',
        db_index=True,
    )

    class Meta:
        ordering = ('document_id', 'sort_order')
        constraints = [
            models.UniqueConstraint(
                fields=('document', 'sort_order'),
                name='drill_topic_document_order_unique',
            ),
        ]
        indexes = [
            models.Index(fields=('document', 'parent'), name='drill_topic_parent_idx'),
        ]

    def __str__(self):
        return self.title


class Question(models.Model):
    """Stable canonical question imported from the supplied question bank."""

    SOURCE_CATEGORY_CHOICES = [
        ('past_exam', 'Past exam'),
        ('adapted_exam', 'Adapted past exam'),
        ('mock_exam', 'Mock paper'),
        ('workbook', 'Workbook'),
        ('competition', 'Competition'),
        ('other_practice', 'Other practice'),
        ('unclassified', 'Unclassified'),
    ]
    RECORD_KIND_CHOICES = [
        ('question', 'Question'),
        ('grouped', 'Grouped extract'),
        ('section', 'Source outline'),
    ]
    SUBJECT_CHOICES = [
        ('math2', 'Mathematics II'),
        ('ei', 'Electronic information'),
        ('other', 'Other'),
    ]
    QUESTION_TYPE_CHOICES = [
        ('unknown', 'Unclassified'),
        ('single_choice', 'Single choice'),
        ('fill_blank', 'Fill in the blank'),
        ('solution', 'Solution'),
    ]
    QUESTION_TYPE_SOURCE_CHOICES = [
        ('', 'Not classified'),
        ('rule', 'Rule-assisted batch'),
        ('agent', 'Agent batch'),
        ('neighbor', 'Neighbor consensus'),
        ('human', 'Human verified'),
        ('import', 'Source metadata'),
    ]

    uuid = models.UUIDField(default=uuid_lib.uuid4, unique=True, editable=False)
    subject = models.CharField(
        max_length=16,
        choices=SUBJECT_CHOICES,
        blank=True,
        default='',
        db_index=True,
    )
    document = models.ForeignKey(
        QuestionDocument,
        on_delete=models.CASCADE,
        related_name='questions',
    )
    topic = models.ForeignKey(
        QuestionTopic,
        null=True,
        blank=True,
        on_delete=models.SET_NULL,
        related_name='questions',
    )
    similarity_topic = models.ForeignKey(
        QuestionTopic,
        null=True,
        blank=True,
        on_delete=models.SET_NULL,
        related_name='similar_questions',
    )
    question_order = models.PositiveIntegerField()
    source_label = models.TextField(blank=True)
    display_label = models.TextField(blank=True)
    prompt_text = models.TextField(blank=True)
    latex_text = models.TextField(blank=True)
    content_mode = models.CharField(max_length=12)
    fingerprint = models.CharField(max_length=64, unique=True)
    confidence = models.FloatField(default=1.0)
    is_past_exam = models.BooleanField(default=False, db_index=True)
    source_category = models.CharField(
        max_length=20,
        choices=SOURCE_CATEGORY_CHOICES,
        default='unclassified',
        db_index=True,
    )
    record_kind = models.CharField(
        max_length=12,
        choices=RECORD_KIND_CHOICES,
        default='question',
        db_index=True,
    )
    is_practiceable = models.BooleanField(default=True, db_index=True)
    classification_reason = models.CharField(max_length=200, blank=True)
    classification_confidence = models.FloatField(default=0.0)
    exam_year = models.PositiveSmallIntegerField(null=True, blank=True, db_index=True)
    exam_variant = models.CharField(max_length=16, blank=True)
    answer_markdown = models.TextField(blank=True)
    answer_source = models.CharField(max_length=32, blank=True)
    answer_confidence = models.FloatField(null=True, blank=True)
    answer_generated_at = models.DateTimeField(null=True, blank=True)
    topic_classification_source = models.CharField(max_length=32, blank=True)
    topic_classification_confidence = models.FloatField(null=True, blank=True)
    question_type = models.CharField(
        max_length=20,
        choices=QUESTION_TYPE_CHOICES,
        default='unknown',
        db_index=True,
    )
    question_type_source = models.CharField(
        max_length=12,
        choices=QUESTION_TYPE_SOURCE_CHOICES,
        blank=True,
        default='',
    )
    question_type_confidence = models.FloatField(null=True, blank=True)
    question_type_human_verified = models.BooleanField(default=False, db_index=True)
    difficulty = models.PositiveSmallIntegerField(null=True, blank=True)
    estimated_time_minutes = models.PositiveSmallIntegerField(null=True, blank=True)
    syllabus_scope = models.CharField(
        max_length=16,
        choices=[
            ('in_scope', 'In scope'),
            ('out_of_scope', 'Out of scope'),
            ('uncertain', 'Uncertain'),
            ('unclassified', 'Unclassified'),
        ],
        default='unclassified',
        db_index=True,
    )
    syllabus_scope_confidence = models.FloatField(null=True, blank=True)
    syllabus_scope_reason = models.CharField(max_length=240, blank=True)

    class Meta:
        ordering = ('document_id', 'question_order')
        constraints = [
            models.UniqueConstraint(
                fields=('document', 'question_order'),
                name='drill_question_document_order_unique',
            ),
        ]
        indexes = [
            models.Index(fields=('similarity_topic', 'question_order'), name='drill_question_similar_idx'),
        ]

    def __str__(self):
        return self.source_label or f'{self.document.title} #{self.question_order}'

    def save(self, *args, **kwargs):
        if not self.subject and self.document_id:
            workspace = self.document.workspace if 'document' in self._state.fields_cache else (
                QuestionDocument.objects.only('workspace').get(pk=self.document_id).workspace
            )
            self.subject = 'math2' if workspace == 'drill' else 'ei'
        super().save(*args, **kwargs)


class QuestionAsset(models.Model):
    """A lossless PNG crop stored in PostgreSQL with the question metadata."""

    source_id = models.PositiveBigIntegerField(unique=True)
    question = models.ForeignKey(Question, on_delete=models.CASCADE, related_name='assets')
    position = models.PositiveSmallIntegerField(default=0)
    asset_type = models.CharField(max_length=24, default='question_crop')
    sha256 = models.CharField(max_length=64)
    mime_type = models.CharField(max_length=64, default='image/png')
    image_data = models.BinaryField()
    width = models.PositiveIntegerField()
    height = models.PositiveIntegerField()
    source_page_index = models.PositiveIntegerField(null=True, blank=True)
    source_x0 = models.FloatField(null=True, blank=True)
    source_y0 = models.FloatField(null=True, blank=True)
    source_x1 = models.FloatField(null=True, blank=True)
    source_y1 = models.FloatField(null=True, blank=True)
    render_dpi = models.PositiveSmallIntegerField(null=True, blank=True, db_index=True)

    class Meta:
        ordering = ('position', 'source_id')
        constraints = [
            models.UniqueConstraint(
                fields=('question', 'sha256'),
                name='drill_question_asset_hash_unique',
            ),
        ]
        indexes = [models.Index(fields=('question', 'position'), name='drill_asset_order_idx')]

    def __str__(self):
        return f'Asset {self.source_id} for {self.question_id}'


class QuestionExamType(models.Model):
    """Audited original answer-format label; independent of legacy paper types."""

    TYPE_CHOICES = [
        ('unknown', 'Unknown'), ('judgment', 'Judgment'), ('choice', 'Choice'),
        ('fill', 'Fill'), ('short_answer', 'Short answer'), ('large', 'Large'),
    ]
    question = models.OneToOneField(Question, on_delete=models.CASCADE, related_name='exam_type')
    source_system = models.CharField(max_length=8, choices=QuestionDocument.WORKSPACE_CHOICES)
    question_type = models.CharField(max_length=16, choices=TYPE_CHOICES)
    subquestion_count = models.PositiveSmallIntegerField(null=True, blank=True)
    classification_source = models.CharField(max_length=24)
    model_id = models.CharField(max_length=64, blank=True)
    classification_version = models.CharField(max_length=40)
    content_hash = models.CharField(max_length=64)
    review_required = models.BooleanField(default=True, db_index=True)
    review_reasons = models.JSONField(default=list, blank=True)
    reason = models.TextField(blank=True)
    evidence_missing = models.TextField(blank=True)
    batch_id = models.CharField(max_length=64, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        indexes = [models.Index(fields=('source_system', 'question_type'), name='drill_examtype_scope_type_idx')]


class QuestionExamTypeEdit(models.Model):
    """Append-only before/after history for explicit human format corrections."""

    question = models.ForeignKey(Question, on_delete=models.CASCADE, related_name='exam_type_edits')
    actor = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.SET_NULL)
    before = models.JSONField()
    after = models.JSONField()
    created_at = models.DateTimeField(auto_now_add=True)


class QuestionRevision(models.Model):
    """Lightweight immutable snapshot used by persisted exam papers.

    Text fields are snapshotted once. Binary crops remain deduplicated in
    ``QuestionAsset`` and are pinned through protected revision references.
    """

    uuid = models.UUIDField(default=uuid_lib.uuid4, unique=True, editable=False)
    question = models.ForeignKey(
        Question, on_delete=models.CASCADE, related_name='revisions',
    )
    number = models.PositiveIntegerField()
    content_hash = models.CharField(max_length=64)
    document_title = models.CharField(max_length=240)
    topic_title = models.TextField(blank=True)
    source_label = models.TextField(blank=True)
    display_label = models.TextField(blank=True)
    prompt_text = models.TextField(blank=True)
    latex_text = models.TextField(blank=True)
    content_mode = models.CharField(max_length=12)
    question_type = models.CharField(max_length=20, choices=Question.QUESTION_TYPE_CHOICES)
    source_category = models.CharField(max_length=20, choices=Question.SOURCE_CATEGORY_CHOICES)
    exam_year = models.PositiveSmallIntegerField(null=True, blank=True)
    exam_variant = models.CharField(max_length=16, blank=True)
    difficulty = models.PositiveSmallIntegerField(null=True, blank=True)
    estimated_time_minutes = models.PositiveSmallIntegerField(null=True, blank=True)
    answer_markdown = models.TextField(blank=True)
    answer_source = models.CharField(max_length=32, blank=True)
    answer_confidence = models.FloatField(null=True, blank=True)
    assets = models.ManyToManyField(
        QuestionAsset, through='QuestionRevisionAsset', related_name='question_revisions',
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ('question_id', '-number')
        constraints = [
            models.UniqueConstraint(
                fields=('question', 'number'), name='drill_revision_question_number_unique',
            ),
            models.UniqueConstraint(
                fields=('question', 'content_hash'), name='drill_revision_question_hash_unique',
            ),
        ]
        indexes = [models.Index(fields=('question', '-number'), name='drill_revision_latest_idx')]

    def __str__(self):
        return f'{self.question_id} · revision {self.number}'

    @classmethod
    def capture(cls, question):
        """Return the matching immutable revision, creating it atomically."""
        with transaction.atomic():
            # Keep nullable topic joins out of the FOR UPDATE statement:
            # PostgreSQL rejects row locks on the nullable side of an outer join.
            locked = Question.objects.select_for_update().get(pk=question.pk)
            assets = list(locked.assets.exclude(asset_type__endswith='_superseded').order_by('asset_type', 'position', 'pk'))
            missing_types = {'question_crop', 'answer_crop'} - {asset.asset_type for asset in assets}
            if missing_types:
                # Independently tracked questions can share an authoritative
                # full page. Pin the same binaries in papers, without copies.
                from drill_sources.models import SourceQuestionAnchor
                source_id = SourceQuestionAnchor.objects.filter(question=locked).values_list(
                    'source_question_id', flat=True,
                ).first()
                if source_id is not None:
                    assets += list(QuestionAsset.objects.filter(question_id=source_id, asset_type__in=missing_types).order_by(
                        'asset_type', 'position', 'pk',
                    ))
            topic = locked.similarity_topic or locked.topic
            values = {
                'document_title': locked.document.display_title or locked.document.title,
                'topic_title': (topic.display_title or topic.title) if topic else '',
                'source_label': locked.source_label,
                'display_label': locked.display_label,
                'prompt_text': locked.prompt_text,
                'latex_text': locked.latex_text,
                'content_mode': locked.content_mode,
                'question_type': locked.question_type,
                'source_category': locked.source_category,
                'exam_year': locked.exam_year,
                'exam_variant': locked.exam_variant,
                'difficulty': locked.difficulty,
                'estimated_time_minutes': locked.estimated_time_minutes,
                'answer_markdown': locked.answer_markdown,
                'answer_source': locked.answer_source,
                'answer_confidence': locked.answer_confidence,
            }
            digest_payload = {
                **values,
                'assets': [
                    [asset.pk, asset.sha256, asset.asset_type, asset.position]
                    for asset in assets
                ],
            }
            content_hash = hashlib.sha256(json.dumps(
                digest_payload, ensure_ascii=False, sort_keys=True,
                separators=(',', ':'), default=str,
            ).encode('utf-8')).hexdigest()
            existing = cls.objects.filter(
                question=locked, content_hash=content_hash,
            ).first()
            if existing:
                return existing
            latest_number = cls.objects.filter(question=locked).aggregate(
                models.Max('number'),
            )['number__max'] or 0
            revision = cls.objects.create(
                question=locked, number=latest_number + 1,
                content_hash=content_hash, **values,
            )
            QuestionRevisionAsset.objects.bulk_create([
                QuestionRevisionAsset(
                    revision=revision, asset=asset,
                    position=asset.position, asset_type=asset.asset_type,
                )
                for asset in assets
            ])
            return revision


class QuestionRevisionAsset(models.Model):
    revision = models.ForeignKey(
        QuestionRevision, on_delete=models.CASCADE, related_name='revision_assets',
    )
    asset = models.ForeignKey(
        QuestionAsset, on_delete=models.PROTECT, related_name='revision_links',
    )
    position = models.PositiveSmallIntegerField()
    asset_type = models.CharField(max_length=24)

    class Meta:
        ordering = ('revision_id', 'asset_type', 'position', 'pk')
        constraints = [
            models.UniqueConstraint(
                fields=('revision', 'asset'), name='drill_revision_asset_unique',
            ),
        ]

    def __str__(self):
        return f'{self.revision_id} · {self.asset_type} · {self.position}'


class QuestionAttempt(models.Model):
    RESULT_CHOICES = [
        ('done', 'Done'),
        ('correct', 'Correct'),
        ('review', 'Needs review'),
        ('reset', 'Reset to unattempted'),
    ]
    OUTCOME_CHOICES = [
        ('unknown', 'Unknown'),
        ('correct', 'Correct'),
        ('incorrect', 'Incorrect'),
        ('incomplete', 'Incomplete'),
    ]
    KNOWLEDGE_CHOICES = [('K0', 'Unknown'), ('K1', 'Partial recall'), ('K2', 'Accurate recall')]
    METHOD_CHOICES = [('M0', 'No starting point'), ('M1', 'Needs a prompt'), ('M2', 'Independent path')]
    EXECUTION_CHOICES = [('E0', 'Could not complete'), ('E1', 'Completed with errors'), ('E2', 'Correct and verified')]
    JUDGEMENT_CHOICES = [('unknown', 'Unknown'), ('self', 'Self assessed'), ('auto', 'Automatically graded')]
    STAGE_CHOICES = [
        ('unknown', 'Unknown'),
        ('first', 'First valid attempt'),
        ('same_day_redo', 'Same-day redo'),
        ('next_day_redo', 'Next-day independent redo'),
        ('review', 'Later review'),
    ]

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='question_attempts',
    )
    question = models.ForeignKey(Question, on_delete=models.CASCADE, related_name='attempts')
    result = models.CharField(max_length=12, choices=RESULT_CHOICES, default='done')
    confidence = models.PositiveSmallIntegerField(null=True, blank=True)
    note = models.TextField(null=True, blank=True)
    time_spent_seconds = models.PositiveIntegerField(null=True, blank=True)
    started_at = models.DateTimeField(null=True, blank=True)
    outcome = models.CharField(max_length=12, choices=OUTCOME_CHOICES, default='unknown', db_index=True)
    knowledge_level = models.CharField(max_length=2, choices=KNOWLEDGE_CHOICES, null=True, blank=True)
    method_level = models.CharField(max_length=2, choices=METHOD_CHOICES, null=True, blank=True)
    execution_level = models.CharField(max_length=2, choices=EXECUTION_CHOICES, null=True, blank=True)
    used_hint = models.BooleanField(null=True, blank=True)
    viewed_answer = models.BooleanField(null=True, blank=True)
    is_independent = models.BooleanField(null=True, blank=True, db_index=True)
    judgement_source = models.CharField(max_length=12, choices=JUDGEMENT_CHOICES, default='unknown')
    training_stage = models.CharField(max_length=20, choices=STAGE_CHOICES, default='unknown', db_index=True)
    attempt_round = models.PositiveIntegerField(null=True, blank=True)
    correction_note = models.TextField(blank=True)
    knowledge_note = models.TextField(blank=True)
    first_step_note = models.TextField(blank=True)
    submission_key = models.UUIDField(null=True, blank=True, unique=True)
    created_at = models.DateTimeField(default=timezone.now, db_index=True)

    class Meta:
        ordering = ('-created_at',)
        indexes = [
            models.Index(fields=('user', 'question'), name='drill_attempt_user_q_idx'),
            models.Index(fields=('user', 'question', '-created_at', '-id'),
                         include=('result',), name='drill_attempt_latest_idx'),
            models.Index(fields=('user', 'created_at'), name='drill_attempt_user_time_idx'),
            models.Index(fields=('user', 'outcome', 'created_at'), name='drill_attempt_diag_idx'),
        ]

    def __str__(self):
        return f'{self.user_id} · {self.question_id} · {self.result}'


class QuestionAttemptError(models.Model):
    """Editable, multi-label diagnosis attached to one immutable attempt."""

    ERROR_CHOICES = [
        ('A', 'Knowledge gap'),
        ('B1', 'Recall failure'),
        ('B2', 'Method start failure'),
        ('B3', 'Method combination failure'),
        ('C1', 'Calculation error'),
        ('C2', 'Symbol / direction / phase / unit error'),
        ('C3', 'Boundary / initial condition / applicability error'),
        ('D', 'Still not understood after explanation'),
    ]

    attempt = models.ForeignKey(QuestionAttempt, on_delete=models.CASCADE, related_name='error_tags')
    code = models.CharField(max_length=2, choices=ERROR_CHOICES, db_index=True)
    is_primary = models.BooleanField(default=False, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ('-is_primary', 'code')
        constraints = [
            models.UniqueConstraint(fields=('attempt', 'code'), name='drill_attempt_error_unique'),
            models.UniqueConstraint(
                fields=('attempt',), condition=models.Q(is_primary=True),
                name='drill_attempt_one_primary_error',
            ),
        ]
        indexes = [models.Index(fields=('code', 'attempt'), name='drill_error_code_attempt_idx')]


class QuestionReviewPlan(models.Model):
    """Per-user remediation queue; attempts remain the immutable evidence."""

    STATUS_CHOICES = [('active', 'Active'), ('completed', 'Completed'), ('paused', 'Paused')]

    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='question_review_plans')
    question = models.ForeignKey(Question, on_delete=models.CASCADE, related_name='review_plans')
    status = models.CharField(max_length=12, choices=STATUS_CHOICES, default='active', db_index=True)
    schedule_days = models.JSONField(default=list)
    step = models.PositiveSmallIntegerField(default=0)
    next_review_at = models.DateTimeField(null=True, blank=True, db_index=True)
    last_attempt = models.ForeignKey(
        QuestionAttempt, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='updated_review_plans',
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=('user', 'question'), name='drill_user_question_review_plan_unique'),
        ]
        indexes = [models.Index(fields=('user', 'status', 'next_review_at'), name='drill_review_due_idx')]


class QuestionUserState(models.Model):
    """Small, private per-user state that does not create an attempt."""

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='question_user_states',
    )
    question = models.ForeignKey(
        Question,
        on_delete=models.CASCADE,
        related_name='user_states',
    )
    note = models.TextField(blank=True)
    is_favorite = models.BooleanField(default=False, db_index=True)
    review_later = models.BooleanField(default=False, db_index=True)
    active_timing_started_at = models.DateTimeField(null=True, blank=True)
    version = models.PositiveIntegerField(default=1)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True, db_index=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=('user', 'question'),
                name='drill_user_question_state_unique',
            ),
        ]
        indexes = [
            models.Index(fields=('user', 'is_favorite'), name='drill_state_favorite_idx'),
            models.Index(fields=('user', 'review_later'), name='drill_state_review_idx'),
        ]

    def __str__(self):
        return f'{self.user_id} · {self.question_id} · saved state'


class LearningShare(models.Model):
    """Seven-day, owner-scoped read capability for learning data."""

    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='learning_shares')
    workspace = models.CharField(max_length=16, choices=QuestionDocument.WORKSPACE_CHOICES)
    token_digest = models.CharField(max_length=64, unique=True, db_index=True)
    kind = models.CharField(max_length=16, choices=[
        ('heatmap', 'Heatmap'), ('daily', 'Daily'), ('weekly', 'Weekly'), ('global', 'Global'),
    ])
    scope = models.JSONField(default=dict)
    include_notes = models.BooleanField(default=True)
    created_at = models.DateTimeField(default=timezone.now)
    expires_at = models.DateTimeField()
    revoked_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        indexes = [models.Index(fields=('owner', 'workspace', 'expires_at'), name='drill_learning_share_owner_idx')]

    @staticmethod
    def digest(token):
        return hashlib.sha256(token.encode('ascii')).hexdigest()

    @classmethod
    def issue(cls, *, owner, workspace, kind, scope, include_notes=True):
        token = secrets.token_urlsafe(32)
        now = timezone.now()
        share = cls.objects.create(
            owner=owner, workspace=workspace, kind=kind, scope=scope,
            include_notes=include_notes, token_digest=cls.digest(token),
            created_at=now, expires_at=now + datetime.timedelta(days=7),
        )
        return share, token


class QuestionTimingSession(models.Model):
    """Legacy tab timers and recoverable foreground question rounds."""

    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='+')
    question = models.ForeignKey(Question, on_delete=models.CASCADE, related_name='timing_sessions')
    client_key = models.UUIDField()
    recovery = models.JSONField(default=dict, blank=True, null=True)
    starts_at = models.DateTimeField()
    stopped_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=('user', 'question', 'client_key'),
                name='drill_timing_user_question_client_unique',
            ),
        ]
        indexes = [
            models.Index(fields=('user', 'question', 'stopped_at'), name='drill_timing_active_idx'),
        ]


class QuestionMarker(models.Model):
    """Independent, combinable learning signals attached by one user."""

    MARKER_CHOICES = [
        ('overconfident', 'Overconfident'),
        ('concept_gap', 'Concept Gap'),
        ('rusty', 'Rusty'),
        ('forgotten', 'Forgotten'),
    ]

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='question_markers',
    )
    question = models.ForeignKey(
        Question,
        on_delete=models.CASCADE,
        related_name='markers',
    )
    code = models.CharField(max_length=24, choices=MARKER_CHOICES)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=('user', 'question', 'code'),
                name='drill_user_question_marker_unique',
            ),
        ]
        indexes = [
            models.Index(fields=('user', 'code'), name='drill_marker_user_code_idx'),
            models.Index(fields=('user', 'question'), name='drill_marker_user_q_idx'),
        ]

    def __str__(self):
        return f'{self.user_id} · {self.question_id} · {self.code}'


class QuestionErratum(models.Model):
    """Public, auditable correction report for a shared question."""

    KIND_CHOICES = [
        ('crop', 'Image / crop'),
        ('question', 'Question content'),
        ('answer', 'Answer / explanation'),
        ('formula', 'Formula rendering'),
        ('metadata', 'Label / topic'),
        ('other', 'Other'),
    ]
    STATUS_CHOICES = [
        ('open', 'Open'),
        ('reviewing', 'Reviewing'),
        ('resolved', 'Resolved'),
        ('declined', 'Declined'),
    ]

    question = models.ForeignKey(Question, on_delete=models.CASCADE, related_name='errata')
    reporter = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, related_name='question_errata',
    )
    kind = models.CharField(max_length=16, choices=KIND_CHOICES, default='other', db_index=True)
    description = models.TextField()
    status = models.CharField(max_length=16, choices=STATUS_CHOICES, default='open', db_index=True)
    resolution = models.TextField(blank=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    updated_at = models.DateTimeField(auto_now=True)
    resolved_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ('-created_at', '-pk')
        indexes = [
            models.Index(fields=('status', 'created_at'), name='drill_erratum_status_idx'),
            models.Index(fields=('question', 'created_at'), name='drill_erratum_question_idx'),
        ]

    def __str__(self):
        return f'{self.question_id} · {self.kind} · {self.status}'


class TopicMastery(models.Model):
    """Per-user 892 syllabus mastery and spaced-review state."""

    GRADE_CHOICES = [('A', 'Stable'), ('B', 'Developing'), ('C', 'Weak'), ('D', 'Not learned')]
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='ei_topic_mastery')
    topic = models.ForeignKey(QuestionTopic, on_delete=models.CASCADE, related_name='mastery_records')
    grade = models.CharField(max_length=1, choices=GRADE_CHOICES, default='D', db_index=True)
    system_grade = models.CharField(max_length=1, choices=GRADE_CHOICES, default='D')
    manual_grade = models.CharField(max_length=1, choices=GRADE_CHOICES, null=True, blank=True)
    last_reviewed_at = models.DateTimeField(null=True, blank=True)
    next_review_at = models.DateTimeField(null=True, blank=True, db_index=True)
    correct_streak = models.PositiveSmallIntegerField(default=0)
    independent_last_time = models.BooleanField(null=True, blank=True)
    retention_score = models.PositiveSmallIntegerField(default=0)
    review_count = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=('user', 'topic'), name='drill_user_topic_mastery_unique')]
        indexes = [
            models.Index(fields=('user', 'grade'), name='drill_mastery_user_grade_idx'),
            models.Index(fields=('user', 'next_review_at'), name='drill_mastery_user_due_idx'),
        ]

    def __str__(self):
        return f'{self.user_id} · {self.topic_id} · {self.grade}'


class SignalFormulaMastery(models.Model):
    """Per-user A/B/C mastery and explicit review dates for all five 892 formula banks."""

    GRADE_CHOICES = [('A', 'Fluent'), ('B', 'Developing'), ('C', 'Weak')]

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='signal_formula_mastery',
    )
    formula_key = models.CharField(max_length=80, db_index=True)
    grade = models.CharField(max_length=1, choices=GRADE_CHOICES)
    last_reviewed_on = models.DateField(db_index=True)
    next_review_on = models.DateField(null=True, blank=True, db_index=True)
    due_dates = models.JSONField(default=list, blank=True)
    review_count = models.PositiveIntegerField(default=1)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=('user', 'formula_key'),
                name='drill_user_signal_formula_unique',
            ),
        ]
        indexes = [
            models.Index(
                fields=('user', 'next_review_on'),
                name='drill_formula_user_due_idx',
            ),
            models.Index(
                fields=('user', 'grade'),
                name='drill_formula_user_grade_idx',
            ),
        ]

    def __str__(self):
        return f'{self.user_id} · {self.formula_key} · {self.grade}'


class ExamBlueprint(models.Model):
    """Immutable-by-convention, versioned composition rules for one paper mode."""

    MODE_CHOICES = [
        ('standard', 'Standard mock'),
        ('intensive', 'Intensive'),
        ('weak', 'Weak-point training'),
    ]

    uuid = models.UUIDField(default=uuid_lib.uuid4, unique=True, editable=False)
    code = models.SlugField(max_length=80, unique=True)
    title = models.CharField(max_length=160)
    subject = models.CharField(max_length=16, choices=Question.SUBJECT_CHOICES, db_index=True)
    mode = models.CharField(max_length=16, choices=MODE_CHOICES, db_index=True)
    version = models.PositiveSmallIntegerField(default=1)
    duration_minutes = models.PositiveSmallIntegerField()
    total_score = models.PositiveSmallIntegerField()
    cooldown_days = models.PositiveSmallIntegerField(default=14)
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ('subject', 'mode', '-version')
        constraints = [
            models.UniqueConstraint(
                fields=('subject', 'mode', 'version'),
                name='drill_blueprint_subject_mode_version_unique',
            ),
        ]

    def __str__(self):
        return f'{self.title} v{self.version}'


class ExamBlueprintSection(models.Model):
    blueprint = models.ForeignKey(
        ExamBlueprint,
        on_delete=models.CASCADE,
        related_name='sections',
    )
    order = models.PositiveSmallIntegerField()
    title = models.CharField(max_length=120)
    question_type = models.CharField(max_length=20, choices=Question.QUESTION_TYPE_CHOICES)
    question_count = models.PositiveSmallIntegerField()
    score_per_question = models.DecimalField(max_digits=5, decimal_places=2)
    chapter_weights = models.JSONField(default=dict, blank=True)
    difficulty_weights = models.JSONField(default=dict, blank=True)
    max_per_topic = models.PositiveSmallIntegerField(null=True, blank=True)

    class Meta:
        ordering = ('blueprint_id', 'order')
        constraints = [
            models.UniqueConstraint(
                fields=('blueprint', 'order'),
                name='drill_blueprint_section_order_unique',
            ),
        ]

    def __str__(self):
        return f'{self.blueprint.code} · {self.title}'


class ExamPaper(models.Model):
    STATUS_CHOICES = [
        ('generated', 'Generated'),
        ('in_progress', 'In progress'),
        ('completed', 'Completed'),
    ]

    uuid = models.UUIDField(default=uuid_lib.uuid4, unique=True, editable=False)
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='exam_papers',
    )
    blueprint = models.ForeignKey(
        ExamBlueprint,
        on_delete=models.PROTECT,
        related_name='papers',
    )
    seed = models.PositiveBigIntegerField()
    generation_options = models.JSONField(default=dict, blank=True)
    mode = models.CharField(max_length=16, choices=ExamBlueprint.MODE_CHOICES)
    status = models.CharField(max_length=16, choices=STATUS_CHOICES, default='generated', db_index=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    started_at = models.DateTimeField(null=True, blank=True)
    completed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ('-created_at', '-pk')
        indexes = [models.Index(fields=('user', 'created_at'), name='drill_paper_user_time_idx')]

    def __str__(self):
        return f'{self.user_id} · {self.blueprint.code} · {self.uuid}'


class ExamPaperItem(models.Model):
    RESULT_CHOICES = [
        ('unanswered', 'Unanswered'),
        ('correct', 'Correct'),
        ('incorrect', 'Incorrect'),
        ('review', 'Needs review'),
    ]

    paper = models.ForeignKey(ExamPaper, on_delete=models.CASCADE, related_name='items')
    section = models.ForeignKey(ExamBlueprintSection, on_delete=models.PROTECT, related_name='+')
    question = models.ForeignKey(Question, on_delete=models.PROTECT, related_name='paper_items')
    question_revision = models.ForeignKey(
        QuestionRevision, on_delete=models.PROTECT, related_name='paper_items',
    )
    position = models.PositiveSmallIntegerField()
    score = models.DecimalField(max_digits=5, decimal_places=2)
    selected_fingerprint = models.CharField(max_length=64)
    self_score = models.DecimalField(max_digits=5, decimal_places=2, null=True, blank=True)
    self_note = models.TextField(blank=True)
    user_answer = models.TextField(blank=True)
    result = models.CharField(max_length=16, choices=RESULT_CHOICES, default='unanswered', db_index=True)
    time_spent_seconds = models.PositiveIntegerField(null=True, blank=True)
    submitted_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ('paper_id', 'position')
        constraints = [
            models.UniqueConstraint(fields=('paper', 'position'), name='drill_paper_item_position_unique'),
            models.UniqueConstraint(fields=('paper', 'question'), name='drill_paper_item_question_unique'),
            models.CheckConstraint(
                check=models.Q(self_score__isnull=True) | (models.Q(self_score__gte=0) & models.Q(self_score__lte=models.F('score'))),
                name='drill_paper_item_self_score_range',
            ),
        ]
        indexes = [models.Index(fields=('paper', 'position'), name='drill_paper_item_order_idx')]

    def __str__(self):
        return f'{self.paper_id} · {self.position} · {self.question_id}'


class DrillContentShare(models.Model):
    """Hashed public capability for one question or one persisted paper."""

    owner = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='drill_content_shares',
    )
    workspace = models.CharField(max_length=16, choices=QuestionDocument.WORKSPACE_CHOICES)
    question = models.ForeignKey(
        Question,
        null=True,
        blank=True,
        on_delete=models.CASCADE,
        related_name='public_shares',
    )
    paper = models.ForeignKey(
        ExamPaper,
        null=True,
        blank=True,
        on_delete=models.CASCADE,
        related_name='public_shares',
    )
    token_digest = models.CharField(max_length=64, unique=True, db_index=True)
    token_encrypted = models.TextField(blank=True)
    is_canonical = models.BooleanField(default=False, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    revoked_at = models.DateTimeField(null=True, blank=True)
    is_active = models.BooleanField(default=True, db_index=True)

    class Meta:
        ordering = ('-created_at', '-pk')
        constraints = [
            models.CheckConstraint(
                check=(
                    models.Q(question__isnull=False, paper__isnull=True)
                    | models.Q(question__isnull=True, paper__isnull=False)
                ),
                name='drill_share_exactly_one_resource',
            ),
            models.UniqueConstraint(
                fields=('question',),
                condition=models.Q(is_canonical=True, question__isnull=False),
                name='drill_share_one_canonical_question',
            ),
            models.UniqueConstraint(
                fields=('paper',),
                condition=models.Q(is_canonical=True, paper__isnull=False),
                name='drill_share_one_canonical_paper',
            ),
        ]
        indexes = [
            models.Index(fields=('owner', 'question'), name='drill_share_owner_q_idx'),
            models.Index(fields=('owner', 'paper'), name='drill_share_owner_p_idx'),
        ]

    @staticmethod
    def digest(raw_token):
        return hashlib.sha256(raw_token.strip().encode('utf-8')).hexdigest()

    @classmethod
    def issue(cls, *, owner, workspace, question=None, paper=None):
        prefix = 'question' if question is not None else 'paper'
        raw_token = f'{prefix}_{secrets.token_urlsafe(32)}'
        share = cls.objects.create(
            owner=owner,
            workspace=workspace,
            question=question,
            paper=paper,
            token_digest=cls.digest(raw_token),
        )
        return share, raw_token

    @property
    def token_context(self):
        if self.question_id:
            return f'drill-share:question:{self.question_id}'
        return f'drill-share:paper:{self.paper_id}'

    def recover_token(self):
        from tracker.data_encryption import decrypt_payload

        payload = decrypt_payload(
            self.token_encrypted,
            user_id=self.owner_id,
            context=self.token_context,
        )
        raw_token = str(payload.get('token', ''))
        if not raw_token or self.digest(raw_token) != self.token_digest:
            raise ValueError('The stored share token failed verification.')
        return raw_token

    @classmethod
    def get_or_issue(cls, *, owner, workspace, question=None, paper=None):
        """Return one recoverable canonical link while preserving legacy URLs."""
        from tracker.data_encryption import encrypt_payload, master_key

        if (question is None) == (paper is None):
            raise ValueError('Provide exactly one shared resource.')
        with transaction.atomic():
            if question is not None:
                question = Question.objects.select_for_update().get(pk=question.pk)
                lookup = {'question': question}
            else:
                paper = ExamPaper.objects.select_for_update().get(pk=paper.pk)
                lookup = {'paper': paper}
            # The first click after this upgrade retires every legacy duplicate;
            # from then on exactly one active, recoverable URL represents the resource.
            cls.objects.filter(
                **lookup,
                is_active=True,
                is_canonical=False,
            ).update(is_active=False, revoked_at=timezone.now())
            existing = cls.objects.select_related('owner').filter(
                **lookup,
                is_canonical=True,
                is_active=True,
                revoked_at__isnull=True,
            ).first()
            if existing is not None:
                return existing, existing.recover_token(), False

            # Ensure the server key exists before publishing the database row.
            master_key(create=True)
            prefix = 'question' if question is not None else 'paper'
            raw_token = f'{prefix}_{secrets.token_urlsafe(32)}'
            share = cls.objects.create(
                owner=owner,
                workspace=workspace,
                question=question,
                paper=paper,
                token_digest=cls.digest(raw_token),
                is_canonical=True,
            )
            share.token_encrypted = encrypt_payload(
                {'token': raw_token},
                user_id=owner.pk,
                context=share.token_context,
            )
            share.save(update_fields=('token_encrypted',))
            return share, raw_token, True

    def revoke(self):
        if not self.is_active:
            return False
        self.is_active = False
        self.is_canonical = False
        self.revoked_at = timezone.now()
        self.save(update_fields=('is_active', 'is_canonical', 'revoked_at'))
        return True

    def __str__(self):
        resource = f'question {self.question_id}' if self.question_id else f'paper {self.paper_id}'
        return f'{self.workspace} share for {resource}'


class DrillLoginHandoff(models.Model):
    """Short-lived, one-time authentication handoff from Timer to Drill."""

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='+',
    )
    token_digest = models.CharField(max_length=64, unique=True, db_index=True)
    target_path = models.CharField(max_length=16384, default='/practice')
    target_site = models.CharField(
        max_length=16,
        choices=[
            *QuestionDocument.WORKSPACE_CHOICES,
            ('dash', 'Operations dashboard'),
            ('ip', 'Direct IP entry point'),
        ],
        default='drill',
    )
    expires_at = models.DateTimeField(db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ('-created_at',)

    @staticmethod
    def digest(raw_token):
        return hashlib.sha256(raw_token.encode('ascii')).hexdigest()

    @classmethod
    def issue(cls, *, user, target_path, target_site='drill', lifetime_seconds=90):
        now = timezone.now()
        cls.objects.filter(expires_at__lte=now).delete()
        raw_token = f'drill_{secrets.token_urlsafe(32)}'
        handoff = cls.objects.create(
            user=user,
            token_digest=cls.digest(raw_token),
            target_path=target_path,
            target_site=target_site,
            expires_at=now + datetime.timedelta(seconds=lifetime_seconds),
        )
        return handoff, raw_token


class LearningRecoveryState(models.Model):
    """Resume locations and the one foreground practice lease; never statistics."""
    user = models.OneToOneField(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='learning_recovery')
    locations = models.JSONField(default=dict, blank=True)
    last_workspace = models.CharField(max_length=16, blank=True)
    version = models.PositiveIntegerField(default=0)
    active_timer = models.ForeignKey(QuestionTimingSession, null=True, blank=True, on_delete=models.SET_NULL, related_name='+')
    updated_at = models.DateTimeField(auto_now=True)


class QuestionSearchDocument(models.Model):
    """Disposable public question text projection; never user notes or answers."""
    question = models.OneToOneField(Question, primary_key=True, on_delete=models.CASCADE, related_name='search_document')
    workspace = models.CharField(max_length=16, db_index=True)
    schema_version = models.PositiveSmallIntegerField(default=1)
    source_hash = models.CharField(max_length=64)
    labels_norm = models.TextField(blank=True)
    book_norm = models.TextField(blank=True)
    topics_norm = models.TextField(blank=True)
    body_norm = models.TextField(blank=True)
    formula_norm = models.TextField(blank=True)
    identifiers = models.JSONField(default=list)
    lexeme_refs = models.JSONField(default=list)
    terms = models.JSONField(default=dict)
    coverage = models.JSONField(default=dict)
    indexed_at = models.DateTimeField(default=timezone.now)

    class Meta:
        indexes = [models.Index(fields=('workspace', 'schema_version', 'question'), name='drill_search_ws_schema')]


class QuestionSearchLexeme(models.Model):
    workspace = models.CharField(max_length=16)
    term = models.CharField(max_length=120)
    kind = models.CharField(max_length=16)
    display = models.TextField()
    document_frequency = models.PositiveIntegerField(default=1)
    target = models.JSONField(default=dict)
    target_key = models.CharField(max_length=160, default='')
    schema_version = models.PositiveSmallIntegerField(default=1)

    class Meta:
        constraints = [models.UniqueConstraint(fields=('workspace', 'kind', 'term', 'target_key'), name='drill_search_lexeme_unique')]


class QuestionSearchDirty(models.Model):
    question = models.OneToOneField(Question, primary_key=True, on_delete=models.CASCADE, related_name='search_dirty')
    revision = models.PositiveBigIntegerField(default=1)
    enqueued_at = models.DateTimeField(default=timezone.now)
    attempts = models.PositiveSmallIntegerField(default=0)
    next_retry_at = models.DateTimeField(null=True, blank=True)
    last_error_code = models.CharField(max_length=64, blank=True)


class QuestionSearchState(models.Model):
    workspace = models.CharField(max_length=16, unique=True)
    schema_version = models.PositiveSmallIntegerField(default=1)
    generation = models.PositiveBigIntegerField(default=0)
    aliases_hash = models.CharField(max_length=64, blank=True)
    manifest_hash = models.CharField(max_length=64, blank=True)
    last_completed_at = models.DateTimeField(null=True, blank=True)
    rebuilding = models.BooleanField(default=False)
    ready = models.BooleanField(default=False)
    rebuild_last_pk = models.PositiveBigIntegerField(default=0)
    build_source_version = models.CharField(max_length=64, blank=True)


class QuestionHandwriting(models.Model):
    """Per-user Apple Pencil / handwritten draft synced asynchronously from mobile clients.

    Stores both the native PencilKit binary (for cross-device reload) and a rendered
    PNG preview (for fast Agent/human grading without requiring macOS/PencilKit).
    """

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='question_handwritings',
    )
    question = models.ForeignKey(
        Question,
        on_delete=models.CASCADE,
        related_name='handwritings',
    )
    workspace = models.CharField(
        max_length=16,
        choices=QuestionDocument.WORKSPACE_CHOICES,
        default='drill',
        db_index=True,
    )
    paper = models.ForeignKey(
        ExamPaper,
        null=True,
        blank=True,
        on_delete=models.SET_NULL,
        related_name='handwritings',
    )
    context_key = models.CharField(max_length=64, blank=True, default='')
    slot = models.CharField(max_length=32, default='overlay')
    drawing_data = models.BinaryField(blank=True, default=b'')
    preview_png = models.BinaryField(blank=True, default=b'')
    preview_width = models.PositiveIntegerField(default=0)
    preview_height = models.PositiveIntegerField(default=0)
    stroke_count = models.PositiveIntegerField(default=0)
    content_sha256 = models.CharField(max_length=64, blank=True, default='', db_index=True)
    client_updated_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True, db_index=True)

    class Meta:
        ordering = ('-updated_at', '-pk')
        constraints = [
            models.UniqueConstraint(
                fields=('user', 'question', 'context_key', 'slot'),
                name='drill_handwriting_user_q_ctx_slot_uniq',
            ),
        ]
        indexes = [
            models.Index(fields=('user', 'workspace', 'updated_at'), name='drill_hw_user_ws_upd_idx'),
            models.Index(fields=('user', 'paper'), name='drill_hw_user_paper_idx'),
        ]

    def __str__(self):
        return f'Handwriting({self.user_id}, q={self.question_id}, {self.context_key or "practice"}:{self.slot})'
