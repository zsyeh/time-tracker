from django.urls import path
from .exam_grading_views import PaperGradingItemView
from .search.suggestions import QuestionSearchSuggestionsView
from .exam_type_views import QuestionExamTypeView
from .learning_shares import manage_learning_shares, revoke_learning_share
from .circuit_selected_views import CircuitSelectedView
from .signal_selected_views import SignalSelectedView
from .analog_selected_views import AnalogSelectedView
from .digital_selected_views import DigitalSelectedView
from .communication_selected_views import CommunicationSelectedView
from .signal_formula_review_views import SignalFormulaReviewView
from .practice_trend_views import PracticeTrendView
from .pdf_page_status_views import PdfPageStatusView
from .collection_preview import CollectionPreviewView
from .special_practice import SpecialPracticeDetailView, SpecialPracticeView
from .diagnostic_views import (
    AttemptDiagnosisView, DiagnosticDashboardView, DiagnosticQuestionListView, ReviewPlanView,
)
from .handwriting_views import (
    DrillHandwritingPreviewView,
    DrillPaperHandwritingListView,
    DrillQuestionHandwritingView,
    DrillRecentHandwritingListView,
)

from .views import (
    DrillAssetView,
    DrillActivityHeatmapView,
    DrillCatalogView,
    DrillHeatmapView,
    DrillBookFeelView,
    DrillBlueprintListView,
    DrillCollectionView,
    DrillErratumView,
    EiCockpitTopicView,
    EiCockpitView,
    DrillInsightView,
    DrillPaperGenerateView,
    DrillPaperDetailView,
    DrillPaperItemView,
    DrillPaperItemReplaceView,
    DrillPaperListCreateView,
    DrillPaperPdfView,
    DrillPaperReviewView,
    DrillPaperShareView,
    DrillProgressView,
    DrillQuestionAttemptView,
    DrillQuestionDetailView,
    DrillQuestionListView,
    DrillQuestionShareView,
    DrillQuestionMarkerView,
    DrillQuestionTimingView,
    DrillQuestionUserStateView,
    DrillSimilarQuestionView,
)


urlpatterns = [
    path('collection-preview/', CollectionPreviewView.as_view(), name='collection_preview'),
    path('search/suggestions/', QuestionSearchSuggestionsView.as_view(), name='question_search_suggestions'),
    path('questions/<uuid:question_uuid>/exam-type/', QuestionExamTypeView.as_view(), name='question_exam_type'),
    path('learning-shares/', manage_learning_shares, name='learning_shares'),
    path('learning-shares/<int:share_id>/', revoke_learning_share, name='learning_share_revoke'),
    path('diagnostics/', DiagnosticDashboardView.as_view(), name='diagnostic_dashboard'),
    path('diagnostics/questions/', DiagnosticQuestionListView.as_view(), name='diagnostic_questions'),
    path('attempts/<int:attempt_id>/diagnosis/', AttemptDiagnosisView.as_view(), name='attempt_diagnosis'),
    path('questions/<uuid:question_uuid>/review-plan/', ReviewPlanView.as_view(), name='question_review_plan'),
    path('pdf-page-status/', PdfPageStatusView.as_view(), name='pdf_page_status'),
    path('practice-trends/', PracticeTrendView.as_view(), name='practice_trends'),
    path('signal-formulas/', SignalFormulaReviewView.as_view(), name='ei_signal_formula_review'),
    path('communication-selected/', CommunicationSelectedView.as_view(), name='ei_communication_selected'),
    path('digital-selected/', DigitalSelectedView.as_view(), name='ei_digital_selected'),
    path('analog-selected/', AnalogSelectedView.as_view(), name='ei_analog_selected'),
    path('signal-selected/', SignalSelectedView.as_view(), name='ei_signal_selected'),
    path('circuit-selected/', CircuitSelectedView.as_view(), name='ei_circuit_selected'),
    path('catalog/', DrillCatalogView.as_view(), name='drill_catalog'),
    path('progress/', DrillProgressView.as_view(), name='drill_progress'),
    path('heatmap/', DrillHeatmapView.as_view(), name='drill_heatmap'),
    path('heatmap/activity/', DrillActivityHeatmapView.as_view(), name='drill_activity_heatmap'),
    path('special-practice/', SpecialPracticeView.as_view(), name='special_practice'),
    path('special-practice/<uuid:paper_uuid>/', SpecialPracticeDetailView.as_view(), name='special_practice_detail'),
    path('collections/', DrillCollectionView.as_view(), name='drill_collections'),
    path('errata/', DrillErratumView.as_view(), name='drill_errata'),
    path('cockpit/', EiCockpitView.as_view(), name='ei_cockpit'),
    path('cockpit/topics/<int:topic_id>/', EiCockpitTopicView.as_view(), name='ei_cockpit_topic'),
    path('feel/', DrillBookFeelView.as_view(), name='drill_book_feel'),
    path('insight/', DrillInsightView.as_view(), name='drill_insight'),
    path('questions/', DrillQuestionListView.as_view(), name='drill_question_list'),
    path('papers/generate/', DrillPaperGenerateView.as_view(), name='drill_paper_generate'),
    path('papers/blueprints/', DrillBlueprintListView.as_view(), name='drill_blueprints'),
    path('papers/', DrillPaperListCreateView.as_view(), name='drill_papers'),
    path('papers/<uuid:paper_uuid>/', DrillPaperDetailView.as_view(), name='drill_paper_detail'),
    path('papers/<uuid:paper_uuid>/items/<int:position>/grading/', PaperGradingItemView.as_view(), name='paper_grading_item'),
    path('papers/<uuid:paper_uuid>/review/', DrillPaperReviewView.as_view(), name='drill_paper_review'),
    path('papers/<uuid:paper_uuid>/handwriting/', DrillPaperHandwritingListView.as_view(), name='drill_paper_handwriting'),
    path('papers/<uuid:paper_uuid>/share/', DrillPaperShareView.as_view(), name='drill_paper_share'),
    path(
        'papers/<uuid:paper_uuid>/pdf/<str:kind>/',
        DrillPaperPdfView.as_view(),
        name='drill_paper_pdf',
    ),
    path('papers/<uuid:paper_uuid>/items/<int:position>/replace/',
         DrillPaperItemReplaceView.as_view(), name='drill_paper_item_replace'),
    path(
        'papers/<uuid:paper_uuid>/items/<int:position>/',
        DrillPaperItemView.as_view(),
        name='drill_paper_item',
    ),
    path(
        'questions/<uuid:question_uuid>/',
        DrillQuestionDetailView.as_view(),
        name='drill_question_detail',
    ),
    path(
        'questions/<uuid:question_uuid>/similar/',
        DrillSimilarQuestionView.as_view(),
        name='drill_question_similar',
    ),
    path(
        'questions/<uuid:question_uuid>/share/',
        DrillQuestionShareView.as_view(),
        name='drill_question_share',
    ),
    path(
        'questions/<uuid:question_uuid>/timing/',
        DrillQuestionTimingView.as_view(),
        name='drill_question_timing',
    ),
    path(
        'questions/<uuid:question_uuid>/attempts/',
        DrillQuestionAttemptView.as_view(),
        name='drill_question_attempt',
    ),
    path(
        'questions/<uuid:question_uuid>/state/',
        DrillQuestionUserStateView.as_view(),
        name='drill_question_user_state',
    ),
    path(
        'questions/<uuid:question_uuid>/markers/',
        DrillQuestionMarkerView.as_view(),
        name='drill_question_markers',
    ),
    path(
        'questions/<uuid:question_uuid>/handwriting/',
        DrillQuestionHandwritingView.as_view(),
        name='drill_question_handwriting',
    ),
    path(
        'handwriting/recent/',
        DrillRecentHandwritingListView.as_view(),
        name='drill_handwriting_recent',
    ),
    path(
        'handwriting/<int:handwriting_id>/preview.png',
        DrillHandwritingPreviewView.as_view(),
        name='drill_handwriting_preview',
    ),
    path('assets/<int:asset_id>/', DrillAssetView.as_view(), name='drill_asset'),
]
