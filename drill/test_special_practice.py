from django.test import TestCase, override_settings
from django.contrib.auth import get_user_model
from django.core.management import call_command
from io import StringIO
from . import test_focus_training
from .special_practice import push_special_practice
from .models import ExamPaper,QuestionAttempt

@override_settings(DRILL_HOSTS=['testserver'], SECURE_SSL_REDIRECT=False)
class SpecialPracticeTests(TestCase):
    setUp=test_focus_training.FocusTrainingTests.setUp
    question=test_focus_training.FocusTrainingTests.question
    def push(self,ids,key='test'):
        return push_special_practice(user=self.user,workspace='drill',key=key,title='导数专项',question_uuids=ids)
    def test_order_idempotency_and_no_automatic_attempts(self):
        a,b=self.question(1),self.question(2)
        p,created=self.push([str(b.uuid),str(a.uuid)])
        self.assertTrue(created)
        self.assertEqual(list(p.items.order_by('position').values_list('question_id',flat=True)),[b.pk,a.pk])
        self.assertFalse(self.push([str(b.uuid),str(a.uuid)])[1])
        self.assertEqual(QuestionAttempt.objects.count(),0)
        with self.assertRaises(ValueError):self.push([str(a.uuid),str(b.uuid)])
    def test_invalid_push_is_atomic_and_workspace_scoped(self):
        q=self.question(1)
        for ids in [[str(q.uuid)]*2,['00000000-0000-0000-0000-000000000001']]:
            with self.assertRaises(ValueError):self.push(ids)
        with self.assertRaises(ValueError):
            push_special_practice(user=self.user,workspace='ei',key='x',title='x',question_uuids=[str(q.uuid)])
        self.assertEqual(ExamPaper.objects.filter(blueprint__code__startswith='special-practice-').count(),0)
    def test_api_is_private_not_in_exams_and_supports_collection_navigation(self):
        a,b=self.question(1),self.question(2)
        paper,_=self.push([str(b.uuid),str(a.uuid)])
        self.client.force_login(self.user)
        result=self.client.get('/api/drill/special-practice/').json()['results']
        self.assertEqual(result[0]['first_question'],str(b.uuid));self.assertEqual(result[0]['question_count'],2)
        self.assertEqual(self.client.get('/api/drill/papers/').json()['results'],[])
        preview=self.client.get('/api/drill/collection-preview/',{'source':'paper','paper':str(paper.uuid)})
        self.assertEqual(preview.status_code,200)
        self.assertEqual([v['question_uuid'] for v in preview.json()['results']],[str(b.uuid),str(a.uuid)])
        self.assertEqual(self.client.get('/drill/special-practice').status_code,200)
        self.client.force_login(get_user_model().objects.create_user('special-other'))
        self.assertEqual(self.client.get('/api/drill/special-practice/').json()['results'],[])
        self.assertEqual(self.client.get('/api/drill/collection-preview/',{'source':'paper','paper':str(paper.uuid)}).status_code,404)

    def test_special_collection_uses_existing_share_without_private_learning_data(self):
        from .models import DrillContentShare
        from .sharing import public_share_context,share_markdown
        from django.test import RequestFactory
        a,b=self.question(1),self.question(2)
        paper,_=self.push([str(b.uuid),str(a.uuid)])
        self.client.force_login(self.user)
        url=f'/api/drill/papers/{paper.uuid}/share/'
        response=self.client.post(url,{},content_type='application/json')
        self.assertEqual(response.status_code,201)
        self.assertEqual(self.client.post(url,{},content_type='application/json').status_code,200)
        share=DrillContentShare.objects.get(paper=paper)
        req=RequestFactory().get('/',HTTP_HOST='testserver')
        context=public_share_context(req,share,share.recover_token())
        self.assertEqual(context['title'],'导数专项')
        self.assertEqual(context['subtitle'],'2 questions · 专练题单')
        self.assertEqual(context['open_path'],'/special-practice')
        self.assertEqual([v['practice_path'] for v in context['items']],[f'/practice/{b.uuid}',f'/practice/{a.uuid}'])
        markdown=share_markdown(context)
        self.assertNotIn('NOISY',markdown)
        self.assertIn('Answer image',markdown)
        self.assertEqual(QuestionAttempt.objects.count(),0)
        self.client.force_login(get_user_model().objects.create_user('no-share-access'))
        self.assertEqual(self.client.post(url,{},content_type='application/json').status_code,404)

    def test_special_practice_detail_and_progress_counts(self):
        a, b, c = self.question(1), self.question(2), self.question(3)
        paper, _ = self.push([str(c.uuid), str(a.uuid), str(b.uuid)], key='agent-batch-1')
        QuestionAttempt.objects.create(user=self.user, question=c, result='correct')
        QuestionAttempt.objects.create(user=self.user, question=a, result='review')
        self.client.force_login(self.user)
        listing = self.client.get('/api/drill/special-practice/').json()['results']
        self.assertEqual(listing[0]['attempted_count'], 2)
        self.assertEqual(listing[0]['mastered_count'], 1)
        self.assertEqual(listing[0]['review_count'], 1)
        self.assertEqual(listing[0]['next_unmastered_question'], str(a.uuid))
        detail_resp = self.client.get(f'/api/drill/special-practice/{paper.uuid}/')
        self.assertEqual(detail_resp.status_code, 200)
        detail = detail_resp.json()
        self.assertEqual([item['question_id'] for item in detail['items']], [c.pk, a.pk, b.pk])
        self.assertEqual([item['state'] for item in detail['items']], ['mastered', 'review', 'unattempted'])
        self.assertEqual(detail['next_unmastered_question'], str(a.uuid))
        # Owner and workspace isolation
        self.assertEqual(self.client.get(f'/api/drill/special-practice/{paper.uuid}/', HTTP_X_LEARNING_WORKSPACE='ei').status_code, 404)
        self.client.force_login(get_user_model().objects.create_user('other-agent-user'))
        self.assertEqual(self.client.get(f'/api/drill/special-practice/{paper.uuid}/').status_code, 404)

    def test_question_id_search_and_suggestions(self):
        a, b = self.question(1), self.question(2)
        self.client.force_login(self.user)
        for query in (str(b.pk), f'#{b.pk}', f'id:{b.pk}', f'ID {b.pk}', f'编号{b.pk}'):
            resp = self.client.get('/api/drill/questions/', {'q': query})
            self.assertEqual(resp.status_code, 200, query)
            rows = resp.json()['results']
            self.assertGreaterEqual(len(rows), 1, query)
            self.assertEqual(rows[0]['id'], b.pk, query)
            self.assertEqual(rows[0]['uuid'], str(b.uuid), query)
        sugg = self.client.get('/api/drill/search/suggestions/', {'q': str(b.pk)}).json()['results']
        self.assertTrue(any(item['kind'] == 'question_id' and item['filters']['question_id'] == b.pk for item in sugg))
        detail = self.client.get(f'/api/drill/questions/{b.uuid}/').json()
        self.assertEqual(detail['id'], b.pk)
