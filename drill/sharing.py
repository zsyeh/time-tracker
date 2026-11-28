from urllib.parse import quote
from django.db.models import Prefetch
from django.http import Http404
from django.shortcuts import get_object_or_404

from .models import (
    DrillContentShare,
    ExamPaperItem,
    QuestionAsset,
    QuestionRevisionAsset,
)


def public_share_url(request, workspace, raw_token, suffix=''):
    """Return a public URL that automated readers can fetch from the active node.

    The normal hostname is Cloudflare-fronted and currently targets the promoted
    47 node.  Literal-IP and sslip.io URLs work in browsers, but are rejected by
    several link-preview/AI fetchers as private or unsafe dynamic-DNS targets.
    """
    from django.conf import settings

    prefix = request.META.get('HTTP_X_FORWARDED_PREFIX', '').rstrip('/')
    external_host = request.META.get('HTTP_X_TIME_TRACKER_EXTERNAL_HOST', '')
    host_name = (request.get_host().partition(':')[0] or '').lower()
    explicit_ws = (request.headers.get('X-Learning-Workspace') or '').strip().lower()
    expected_prefix = f'/{workspace}'
    is_local_test = host_name in {'testserver', 'localhost', '127.0.0.1'}
    use_canonical_domain = (
        (prefix == expected_prefix and external_host in {
            '47.95.10.128', f'{workspace}.47-95-10-128.sslip.io',
        })
        or external_host in {'47.95.10.128', 'timer.47-95-10-128.sslip.io', f'{workspace}.47-95-10-128.sslip.io'}
        or host_name in {'47.95.10.128', 'timer.47-95-10-128.sslip.io', f'{workspace}.47-95-10-128.sslip.io'}
        or (explicit_ws in {'drill', 'ei'} and not is_local_test)
    )
    if use_canonical_domain:
        origin = (settings.EI_ORIGIN if workspace == 'ei' else settings.DRILL_ORIGIN).rstrip('/')
        return f'{origin}/share/{raw_token}{suffix}'
    return request.build_absolute_uri(f'/share/{raw_token}{suffix}')


def public_app_path(request, workspace, path):
    prefix = request.META.get('HTTP_X_FORWARDED_PREFIX', '').rstrip('/')
    return f'{prefix}{path}' if prefix == f'/{workspace}' else path


def public_share(raw_token, workspace):
    if len(raw_token) > 128:
        raise Http404
    return get_object_or_404(
        DrillContentShare.objects.select_related(
            'question__document', 'question__similarity_topic', 'paper__blueprint',
        ),
        token_digest=DrillContentShare.digest(raw_token),
        workspace=workspace,
        is_active=True,
        revoked_at__isnull=True,
    )


def _asset_payload(request, workspace, raw_token, asset):
    return {
        'id': asset.pk,
        'url': public_share_url(request, workspace, raw_token, f'/assets/{asset.pk}'),
        'width': asset.width,
        'height': asset.height,
    }


def public_share_context(request, share, raw_token):
    if share.question_id:
        question = share.question
        assets = list(question.assets.only(
            'id', 'question_id', 'position', 'asset_type', 'width', 'height', 'sha256',
        ).order_by('position', 'source_id'))
        question_assets = [asset for asset in assets if asset.asset_type == 'question_crop']
        answer_assets = [asset for asset in assets if asset.asset_type == 'answer_crop']
        answer_markdown = question.answer_markdown
        if not question_assets or (not answer_assets and not answer_markdown):
            from drill_sources.models import SourceQuestionAnchor

            anchor = SourceQuestionAnchor.objects.select_related('source_question').filter(
                question=question,
            ).first()
            if anchor:
                source = anchor.source_question
                source_assets = list(source.assets.only(
                    'id', 'question_id', 'position', 'asset_type', 'width', 'height', 'sha256',
                ).order_by('position', 'source_id'))
                if not question_assets:
                    question_assets = [
                        asset for asset in source_assets if asset.asset_type == 'question_crop'
                    ]
                if not answer_assets and not answer_markdown:
                    answer_assets = [
                        asset for asset in source_assets if asset.asset_type == 'answer_crop'
                    ]
                    answer_markdown = source.answer_markdown
        topic = question.similarity_topic
        items = [{
            'position': 1,
            'label': question.display_label or question.source_label or f'Question {question.question_order}',
            'document': question.document.display_title or question.document.title,
            'topic': (topic.display_title or topic.title) if topic else '',
            'prompt_text': question.prompt_text,
            'latex_text': question.latex_text,
            'question_assets': [
                _asset_payload(request, share.workspace, raw_token, asset)
                for asset in question_assets
            ],
            'answer_markdown': answer_markdown,
            'answer_assets': [
                _asset_payload(request, share.workspace, raw_token, asset)
                for asset in answer_assets
            ],
        }]
        return {
            'kind': 'question',
            'title': items[0]['label'],
            'subtitle': items[0]['document'],
            'workspace': share.workspace,
            'items': items,
            'open_path': public_app_path(request, share.workspace, f'/practice/{question.uuid}'),
        }

    revision_assets = QuestionRevisionAsset.objects.select_related('asset').only(
        'revision_id', 'position', 'asset_type', 'asset__id', 'asset__width', 'asset__height',
    ).order_by('position')
    paper_items = ExamPaperItem.objects.filter(paper=share.paper).select_related(
        'question_revision', 'question',
    ).prefetch_related(Prefetch(
        'question_revision__revision_assets', queryset=revision_assets,
    )).order_by('position')
    links = {}
    for link in DrillContentShare.objects.filter(
        question_id__in=paper_items.values('question_id'), is_canonical=True,
        is_active=True, revoked_at__isnull=True, workspace=share.workspace,
    ).select_related('owner'):
        links[link.question_id] = public_share_url(request, share.workspace, link.recover_token())
    special = share.paper.generation_options.get('special_practice') if share.paper.blueprint.code.startswith('special-practice-') else None
    image_only = bool(special) or share.paper.blueprint.code.startswith(('math2-focus-', 'ei-focus-'))
    items = []
    for paper_item in paper_items:
        revision = paper_item.question_revision
        assets = list(revision.revision_assets.all())
        question_assets = [link.asset for link in assets if link.asset_type == 'question_crop']
        answer_assets = [link.asset for link in assets if link.asset_type == 'answer_crop']
        items.append({
            'position': paper_item.position,
            'share_url': links.get(paper_item.question_id, ''),
            'practice_path': public_app_path(request, share.workspace, f'/practice/{paper_item.question.uuid}'),
            'label': f'Question {paper_item.position:02d}',
            'document': revision.document_title,
            'topic': revision.topic_title,
            'prompt_text': '' if image_only or question_assets else revision.prompt_text,
            'latex_text': '' if image_only or question_assets else revision.latex_text,
            'question_assets': [
                _asset_payload(request, share.workspace, raw_token, asset) for asset in question_assets
            ],
            'answer_markdown': '' if image_only else revision.answer_markdown,
            'answer_assets': [
                _asset_payload(request, share.workspace, raw_token, asset) for asset in answer_assets
            ],
        })
    return {
        'kind': 'paper',
        'title': special['title'] if special else share.paper.blueprint.title,
        'subtitle': f'{len(items)} questions · 专练题单' if special else f'{len(items)} questions · {share.paper.blueprint.total_score} points',
        'workspace': share.workspace,
        'items': items,
        'open_path': public_app_path(request, share.workspace, '/special-practice' if special else '/papers/new'),
    }


def share_markdown(context):
    lines = [f'# {context["title"]}', '', context['subtitle'], '']
    for item in context['items']:
        lines.extend([
            f'## {item["label"]}',
            '',
            '### Question',
            '',
        ])
        if item.get('share_url'):
            lines.extend([f"[Open shared question]({item['share_url']})", ''])
        if item['prompt_text']:
            lines.extend([item['prompt_text'], ''])
        if item['latex_text'] and item['latex_text'] != item['prompt_text']:
            lines.extend(['```tex', item['latex_text'], '```', ''])
        for index, asset in enumerate(item['question_assets'], 1):
            lines.extend([f'![Question image {index}]({asset["url"]})', ''])
        lines.extend(['### Answer and explanation', ''])
        if item['answer_markdown']:
            lines.extend([item['answer_markdown'], ''])
        for index, asset in enumerate(item['answer_assets'], 1):
            lines.extend([f'![Answer image {index}]({asset["url"]})', ''])
        if not item['answer_markdown'] and not item['answer_assets']:
            lines.extend(['No answer is currently available.', ''])
    return '\n'.join(lines).strip() + '\n'


def share_contains_asset(share, asset_id):
    if share.question_id:
        question_ids = [share.question_id]
        from drill_sources.models import SourceQuestionAnchor

        source_id = SourceQuestionAnchor.objects.filter(
            question_id=share.question_id,
        ).values_list('source_question_id', flat=True).first()
        if source_id:
            question_ids.append(source_id)
        return QuestionAsset.objects.filter(pk=asset_id, question_id__in=question_ids).exists()
    return QuestionRevisionAsset.objects.filter(
        asset_id=asset_id,
        revision__paper_items__paper_id=share.paper_id,
    ).exists()
