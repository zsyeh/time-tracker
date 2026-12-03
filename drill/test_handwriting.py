import base64
from io import BytesIO

from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from rest_framework.test import APIClient

from .models import (
    ExamBlueprint,
    ExamBlueprintSection,
    ExamPaper,
    ExamPaperItem,
    Question,
    QuestionDocument,
    QuestionHandwriting,
    QuestionRevision,
)


PNG_BYTES = (
    b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01'
    b'\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc```\x00\x00'
    b'\x00\x04\x00\x01\xf6\x178U\x00\x00\x00\x00IEND\xaeB`\x82'
)


class QuestionHandwritingApiTests(TestCase):
    def setUp(self):
        User = get_user_model()
        self.user_a = User.objects.create_user(username='hw_alice', password='pw')
        self.user_b = User.objects.create_user(username='hw_bob', password='pw')
        self.client_a = APIClient()
        self.client_a.force_authenticate(user=self.user_a)
        self.client_b = APIClient()
        self.client_b.force_authenticate(user=self.user_b)

        self.doc = QuestionDocument.objects.create(
            source_id=990001,
            title='892 Signals',
            workspace='ei',
            filename='892.pdf',
            sha256='a' * 64,
            page_count=10,
        )
        self.question = Question.objects.create(
            document=self.doc,
            question_order=1,
            source_label='Q1',
            display_label='Q1',
            subject='ei',
            question_type='solution',
            fingerprint='1' * 64,
        )
        self.rev = QuestionRevision.objects.create(
            question=self.question,
            number=1,
            document_title=self.doc.title,
            topic_title='Fourier',
            source_label='Q1',
            question_type='solution',
        )

        self.blueprint = ExamBlueprint.objects.create(
            code='ei-hw-test-v1',
            title='EI HW Test',
            subject='ei',
            mode='standard',
            version=99,
            duration_minutes=90,
            total_score=100,
        )
        self.section = ExamBlueprintSection.objects.create(
            blueprint=self.blueprint,
            order=1,
            title='Solutions',
            question_type='solution',
            question_count=1,
            score_per_question=100,
        )
        self.paper = ExamPaper.objects.create(
            user=self.user_a,
            blueprint=self.blueprint,
            seed=42,
            status='in_progress',
        )
        ExamPaperItem.objects.create(
            paper=self.paper,
            section=self.section,
            position=1,
            question=self.question,
            question_revision=self.rev,
            score=100,
        )

    def test_multipart_upload_preview_and_isolation(self):
        url = f'/api/drill/questions/{self.question.uuid}/handwriting/'
        resp = self.client_a.put(
            url,
            data={
                'slot': 'overlay',
                'stroke_count': '5',
                'preview_width': '800',
                'preview_height': '600',
                'drawing_data': SimpleUploadedFile('overlay.pkdrawing', b'pkdata-v1', content_type='application/octet-stream'),
                'preview_png': SimpleUploadedFile('preview.png', PNG_BYTES, content_type='image/png'),
            },
            format='multipart',
            HTTP_X_LEARNING_WORKSPACE='ei',
        )
        self.assertEqual(resp.status_code, 201)
        body = resp.json()
        self.assertEqual(body['status'], 'created')
        self.assertEqual(body['stroke_count'], 5)
        self.assertTrue(body['has_preview'])
        preview_url = body['preview_url']
        self.assertIsNotNone(preview_url)

        # Idempotent re-upload returns unchanged
        resp2 = self.client_a.put(
            url,
            data={
                'slot': 'overlay',
                'stroke_count': '5',
                'preview_width': '800',
                'preview_height': '600',
                'drawing_data': SimpleUploadedFile('overlay.pkdrawing', b'pkdata-v1', content_type='application/octet-stream'),
                'preview_png': SimpleUploadedFile('preview.png', PNG_BYTES, content_type='image/png'),
            },
            format='multipart',
            HTTP_X_LEARNING_WORKSPACE='ei',
        )
        self.assertEqual(resp2.status_code, 200)
        self.assertEqual(resp2.json()['status'], 'unchanged')

        # Owner can fetch preview PNG; other user gets 404
        png_ok = self.client_a.get(preview_url)
        self.assertEqual(png_ok.status_code, 200)
        self.assertEqual(png_ok['Content-Type'], 'image/png')
        self.assertEqual(png_ok.content, PNG_BYTES)

        png_denied = self.client_b.get(preview_url)
        self.assertEqual(png_denied.status_code, 404)

        # User B list is empty
        list_b = self.client_b.get(url, HTTP_X_LEARNING_WORKSPACE='ei')
        self.assertEqual(list_b.status_code, 200)
        self.assertEqual(list_b.json()['results'], [])

    def test_json_b64_exam_handwriting_manifest_and_empty_delete(self):
        url = f'/api/drill/questions/{self.question.uuid}/handwriting/'
        resp = self.client_a.put(
            url,
            data={
                'slot': 'overlay',
                'paper_uuid': str(self.paper.uuid),
                'stroke_count': 12,
                'preview_width': 1024,
                'preview_height': 768,
                'drawing_b64': base64.b64encode(b'exam-pk-bytes').decode('ascii'),
                'preview_png_b64': base64.b64encode(PNG_BYTES).decode('ascii'),
            },
            format='json',
            HTTP_X_LEARNING_WORKSPACE='ei',
        )
        self.assertEqual(resp.status_code, 201)
        self.assertEqual(resp.json()['context_key'], f'paper:{self.paper.uuid}')

        # Single-request paper handwriting manifest returns item + preview_url
        manifest = self.client_a.get(
            f'/api/drill/papers/{self.paper.uuid}/handwriting/',
            HTTP_X_LEARNING_WORKSPACE='ei',
        )
        self.assertEqual(manifest.status_code, 200)
        data = manifest.json()
        self.assertEqual(data['item_count'], 1)
        self.assertEqual(len(data['items'][0]['handwritings']), 1)
        self.assertEqual(data['items'][0]['handwritings'][0]['stroke_count'], 12)

        # Recent endpoint lists it
        recent = self.client_a.get('/api/drill/handwriting/recent/?workspace=ei')
        self.assertEqual(recent.status_code, 200)
        self.assertEqual(recent.json()['count'], 1)

        # Empty upload deletes the record
        clear_resp = self.client_a.put(
            url,
            data={
                'slot': 'overlay',
                'paper_uuid': str(self.paper.uuid),
                'stroke_count': 0,
            },
            format='json',
            HTTP_X_LEARNING_WORKSPACE='ei',
        )
        self.assertEqual(clear_resp.status_code, 200)
        self.assertEqual(clear_resp.json()['status'], 'deleted')
        self.assertEqual(QuestionHandwriting.objects.filter(user=self.user_a).count(), 0)
