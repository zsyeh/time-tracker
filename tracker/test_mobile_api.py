import datetime
import hashlib

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from drill.models import Question, QuestionAsset, QuestionDocument
from tracker.models import LearningIssue, MobileAuthToken, TimeLog

User = get_user_model()


@override_settings(
    ALLOWED_HOSTS=['testserver', '47.95.10.128', 'timer.ehzsy.site', 'drill.ehzsy.site', 'ei.ehzsy.site'],
    CACHES={'default': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache'}},
)
class MobileNativeApiTests(TestCase):
    def setUp(self):
        cache.clear()
        self.user = User.objects.create_user(username='eh', password='test-password-123')
        self.other = User.objects.create_user(username='other', password='other-password-123')
        self.inactive = User.objects.create_user(
            username='disabled_user', password='disabled-password-123', is_active=False,
        )
        self.client = APIClient()

        self.drill_doc = QuestionDocument.objects.create(
            source_id=990001,
            workspace='drill',
            filename='math-book.pdf',
            title='Math Book',
            display_title='Math Book',
            sha256='1' * 64,
            page_count=10,
        )
        self.drill_q = Question.objects.create(
            document=self.drill_doc,
            question_order=1,
            source_label='M-1',
            display_label='M-1',
            prompt_text='Evaluate integral.',
            content_mode='text',
            fingerprint='2' * 64,
        )
        png_bytes = b'\x89PNG\r\n\x1a\n' + b'\x00' * 32
        self.drill_asset = QuestionAsset.objects.create(
            source_id=990001,
            question=self.drill_q,
            asset_type='question_crop',
            position=1,
            width=400,
            height=200,
            mime_type='image/png',
            sha256=hashlib.sha256(png_bytes).hexdigest(),
            image_data=png_bytes,
        )

        self.ei_doc = QuestionDocument.objects.create(
            source_id=990002,
            workspace='ei',
            filename='signals-book.pdf',
            title='Signals Book',
            display_title='Signals Book',
            sha256='3' * 64,
            page_count=12,
        )
        self.ei_q = Question.objects.create(
            document=self.ei_doc,
            question_order=1,
            source_label='EI-1',
            display_label='EI-1',
            prompt_text='Find Laplace transform.',
            content_mode='text',
            fingerprint='4' * 64,
        )

    def _bearer_headers(self, raw_token, **extra):
        headers = {'HTTP_AUTHORIZATION': f'Bearer {raw_token}'}
        headers.update(extra)
        return headers

    def test_mobile_login_bootstrap_preferences_and_logout_lifecycle(self):
        resp = self.client.post(
            '/api/mobile/auth/login/',
            {'username': 'eh', 'password': 'test-password-123', 'device_name': 'iPad Pro', 'platform': 'ipados'},
            format='json',
        )
        self.assertEqual(resp.status_code, 201)
        data = resp.json()
        raw_token = data['token']
        self.assertTrue(raw_token.startswith('los_'))
        self.assertEqual(data['user']['username'], 'eh')
        self.assertEqual(data['share_origins']['timer'], 'https://timer.ehzsy.site')
        self.assertEqual(data['share_origins']['drill'], 'https://drill.ehzsy.site')
        self.assertEqual(data['share_origins']['ei'], 'https://ei.ehzsy.site')

        # Bootstrap works with Bearer token without CSRF
        boot = self.client.get('/api/mobile/bootstrap/', **self._bearer_headers(raw_token))
        self.assertEqual(boot.status_code, 200)
        self.assertTrue(boot.json()['sprint_available'])

        # UserPreferences GET & PATCH work with Bearer token
        pref_get = self.client.get('/api/user-preferences/', **self._bearer_headers(raw_token))
        self.assertEqual(pref_get.status_code, 200)
        base_rev = pref_get.json()['field_revisions']['appearance']
        pref_patch = self.client.patch(
            '/api/user-preferences/',
            {
                'schema_version': 1,
                'changes': {'appearance': 'dark'},
                'base_revisions': {'appearance': base_rev},
            },
            format='json',
            **self._bearer_headers(raw_token),
        )
        self.assertEqual(pref_patch.status_code, 200)
        self.assertEqual(pref_patch.json()['values']['appearance'], 'dark')

        # Account affinity mismatch returns 409
        mismatch = self.client.get(
            '/api/mobile/bootstrap/',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_USER_ID=str(self.other.pk)),
        )
        self.assertEqual(mismatch.status_code, 409)

        # Session list & logout revokes token
        sessions = self.client.get('/api/mobile/auth/sessions/', **self._bearer_headers(raw_token))
        self.assertEqual(sessions.status_code, 200)
        self.assertEqual(len(sessions.json()['results']), 1)
        self.assertTrue(sessions.json()['results'][0]['is_current'])

        logout_resp = self.client.post('/api/mobile/auth/logout/', **self._bearer_headers(raw_token))
        self.assertEqual(logout_resp.status_code, 204)

        after_logout = self.client.get('/api/mobile/bootstrap/', **self._bearer_headers(raw_token))
        self.assertIn(after_logout.status_code, (401, 403))
        self.assertIn('Invalid or expired mobile token', after_logout.json()['detail'])

    def test_inactive_account_and_web_handoff_exchange(self):
        resp = self.client.post(
            '/api/mobile/auth/login/',
            {'username': 'disabled_user', 'password': 'disabled-password-123'},
            format='json',
        )
        self.assertEqual(resp.status_code, 403)

        # Authenticated web session mints one-time code for Passkey/Web handoff
        self.client.force_login(self.user)
        handoff_resp = self.client.get('/api/mobile/auth/web-handoff/?device_name=iPhone+17&platform=ios')
        self.assertEqual(handoff_resp.status_code, 302)
        self.assertTrue(handoff_resp['Location'].startswith('learningos://auth-callback?code='))
        code = handoff_resp['Location'].split('code=', 1)[1]

        anon = APIClient()
        ex = anon.post('/api/mobile/auth/exchange/', {'code': code}, format='json')
        self.assertEqual(ex.status_code, 201)
        self.assertEqual(ex.json()['user']['username'], 'eh')

        # Replay of one-time code must fail
        replay = anon.post('/api/mobile/auth/exchange/', {'code': code}, format='json')
        self.assertEqual(replay.status_code, 401)

    def test_workspace_header_asset_etag_and_canonical_domain_shares(self):
        _tok, raw_token = MobileAuthToken.issue(user=self.user, device_name='iPad', platform='ipados')

        # Same IP host can query Drill and EI cleanly via X-Learning-Workspace
        drill_list = self.client.get(
            '/api/drill/questions/',
            HTTP_HOST='47.95.10.128',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_WORKSPACE='drill'),
        )
        self.assertEqual(drill_list.status_code, 200)
        self.assertEqual([q['display_label'] for q in drill_list.json()['results']], ['M-1'])

        ei_list = self.client.get(
            '/api/drill/questions/',
            HTTP_HOST='47.95.10.128',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_WORKSPACE='ei'),
        )
        self.assertEqual(ei_list.status_code, 200)
        self.assertEqual([q['display_label'] for q in ei_list.json()['results']], ['EI-1'])

        # Drill asset supports Bearer auth + conditional ETag 304
        asset_url = f'/api/drill/assets/{self.drill_asset.pk}/'
        a1 = self.client.get(
            asset_url,
            HTTP_HOST='47.95.10.128',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_WORKSPACE='drill'),
        )
        self.assertEqual(a1.status_code, 200)
        etag = a1['ETag']
        a2 = self.client.get(
            asset_url,
            HTTP_HOST='47.95.10.128',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_WORKSPACE='drill', HTTP_IF_NONE_MATCH=etag),
        )
        self.assertEqual(a2.status_code, 304)

        # Canonical domain share URLs when accessed over HTTPS-IP 47.95.10.128
        ei_share = self.client.post(
            f'/api/drill/questions/{self.ei_q.uuid}/share/',
            HTTP_HOST='47.95.10.128',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_WORKSPACE='ei'),
        )
        self.assertEqual(ei_share.status_code, 201)
        self.assertTrue(ei_share.json()['share_url'].startswith('https://ei.ehzsy.site/share/'))

        session = TimeLog.objects.create(
            user=self.user,
            category='math',
            start_time=timezone.now() - datetime.timedelta(minutes=40),
            end_time=timezone.now(),
            status='completed',
            title='Calculus',
        )
        timer_share = self.client.post(
            f'/api/sessions/{session.uuid}/share/',
            {},
            format='json',
            HTTP_HOST='47.95.10.128',
            **self._bearer_headers(raw_token),
        )
        self.assertEqual(timer_share.status_code, 201)
        self.assertTrue(timer_share.json()['share_url'].startswith('https://timer.ehzsy.site/share/'))

        # Learning shares view works with Bearer + X-Learning-Workspace
        ls_resp = self.client.get(
            '/api/drill/learning-shares/',
            HTTP_HOST='47.95.10.128',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_WORKSPACE='ei'),
        )
        self.assertEqual(ls_resp.status_code, 200)
        self.assertIn('shares', ls_resp.json())

    def test_idempotency_key_deduplicates_offline_issue_and_erratum_replays(self):
        _tok, raw_token = MobileAuthToken.issue(user=self.user, device_name='iPad', platform='ipados')

        r1 = self.client.post(
            '/api/issues/',
            {'subject': 'math', 'issue_type': 'concept_error', 'description': 'Limit edge case'},
            format='json',
            **self._bearer_headers(raw_token, HTTP_IDEMPOTENCY_KEY='offline-issue-1'),
        )
        r2 = self.client.post(
            '/api/issues/',
            {'subject': 'math', 'issue_type': 'concept_error', 'description': 'Limit edge case'},
            format='json',
            **self._bearer_headers(raw_token, HTTP_IDEMPOTENCY_KEY='offline-issue-1'),
        )
        self.assertEqual(r1.status_code, 201)
        self.assertEqual(r2.status_code, 201)
        self.assertEqual(r1.json()['id'], r2.json()['id'])
        self.assertEqual(LearningIssue.objects.filter(user=self.user).count(), 1)

        e1 = self.client.post(
            '/api/drill/errata/',
            {'question_uuid': str(self.drill_q.uuid), 'kind': 'crop', 'description': 'Bottom clipped'},
            format='json',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_WORKSPACE='drill', HTTP_IDEMPOTENCY_KEY='offline-err-1'),
        )
        e2 = self.client.post(
            '/api/drill/errata/',
            {'question_uuid': str(self.drill_q.uuid), 'kind': 'crop', 'description': 'Bottom clipped'},
            format='json',
            **self._bearer_headers(raw_token, HTTP_X_LEARNING_WORKSPACE='drill', HTTP_IDEMPOTENCY_KEY='offline-err-1'),
        )
        self.assertEqual(e1.status_code, 201)
        self.assertEqual(e2.status_code, 201)
        self.assertEqual(e1.json()['id'], e2.json()['id'])
