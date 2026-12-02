<script setup lang="ts">
import { uiText } from '../lib/uiText'
import { onMounted, ref } from 'vue'
import { api } from '../lib/api'

type Grade = 'A'|'B'|'C'|'D'
interface Topic { id:number; chapter:string; title:string; requirement:string; requirement_excerpt:string; grade:Grade; attempts:number; accuracy:number|null; average_time_seconds:number|null; last_reviewed_at:string|null; next_review_at:string|null; due:boolean; correct_streak:number; retention_score:number; representative_question_uuid:string|null }
interface OfficialChapter { chapter:string; requirements:Array<{level:string;text:string}> }
interface Course { code:string; label:string; coverage_percent:number; counts:Record<Grade,number>; topics:Topic[]; official_syllabus:OfficialChapter[] }
interface Recommendation extends Topic { course:string; reason:string; priority:number }
interface Payload { exam_overview:{source:string;compiled_at:string;duration_minutes:number;total_score:number;course_weight:string;question_structure:Array<{label:string;score:number}>}; coverage_percent:number; counts:Record<Grade,number>; due_count:number; courses:Course[]; recommendations:Recommendation[]; type_stats:Array<{type:string;count:number;accuracy:number|null;average_time_seconds:number|null}>; diagnosis:{largest_gap:string;allocation:string;next_focus:string}; requirement_notice:string }
const data=ref<Payload|null>(null), loading=ref(true), error=ref(''), saving=ref<number|null>(null)
const openCourses=ref(new Set<string>(['circuit']))
function toggleCourse(code:string){ const next=new Set(openCourses.value); next.has(code)?next.delete(code):next.add(code); openCourses.value=next }
function duration(seconds:number|null){ if(seconds===null)return '—'; return seconds>=60?`${Math.floor(seconds/60)}m ${seconds%60}s`:`${seconds}s` }
function requirement(value:string){ return ({master:'掌握',understand:'理解',know:'了解',unspecified:'未核定'} as Record<string,string>)[value]||value }
interface MasterySegment { key:'A'|'B'|'C'|'D'|'uncovered'; label:string; count:number; percent:number }
function courseSegments(course:Course): MasterySegment[] {
  const uncoveredTopics = course.topics.filter(t => t.grade === 'D' && t.attempts === 0 && !t.last_reviewed_at).length
  const gradedSum = course.counts.A + course.counts.B + course.counts.C + course.counts.D
  const extraUncovered = Math.max(0, course.topics.length - gradedSum)
  const dActive = Math.max(0, course.counts.D - uncoveredTopics)
  const uncovered = uncoveredTopics + extraUncovered
  const total = course.counts.A + course.counts.B + course.counts.C + dActive + uncovered
  if (!total) {
    return [
      { key: 'A', label: 'A', count: 0, percent: 0 },
      { key: 'B', label: 'B', count: 0, percent: 0 },
      { key: 'C', label: 'C', count: 0, percent: 0 },
      { key: 'D', label: 'D', count: 0, percent: 0 },
      { key: 'uncovered', label: '未覆盖', count: 0, percent: 100 },
    ]
  }
  const pct = (n: number) => Math.round((n / total) * 1000) / 10
  return [
    { key: 'A', label: 'A 熟练', count: course.counts.A, percent: pct(course.counts.A) },
    { key: 'B', label: 'B 掌握', count: course.counts.B, percent: pct(course.counts.B) },
    { key: 'C', label: 'C 薄弱', count: course.counts.C, percent: pct(course.counts.C) },
    { key: 'D', label: 'D 待补', count: dActive, percent: pct(dActive) },
    { key: 'uncovered', label: '未覆盖', count: uncovered, percent: pct(uncovered) },
  ]
}
function courseSegmentsSummary(course:Course): string {
  return courseSegments(course).map(s => `${s.label} ${s.count} (${Math.round(s.percent)}%)`).join(' · ')
}
async function load(silent=false){
  if(!silent) loading.value=true
  error.value=''
  try{ data.value=await api<Payload>('/api/drill/cockpit/') }
  catch(reason){ error.value=(reason as Error).message }
  finally{ if(!silent) loading.value=false }
}
async function setGrade(topic:Topic,grade:Grade){
  if(topic.grade===grade || saving.value===topic.id) return
  const previous=topic.grade
  topic.grade=grade
  saving.value=topic.id
  try{
    const result=await api<{grade:Grade;next_review_at:string|null;retention_score:number;correct_streak:number}>(`/api/drill/cockpit/topics/${topic.id}/`,{method:'PATCH',body:JSON.stringify({grade,reviewed:true})})
    topic.grade=result.grade
    topic.next_review_at=result.next_review_at
    topic.retention_score=result.retention_score
    topic.correct_streak=result.correct_streak
    void load(true)
  }catch(reason){
    topic.grade=previous
    error.value=(reason as Error).message
  }finally{ saving.value=null }
}
onMounted(()=>void load())
</script>
<template><section class="page cockpit-page"><header class="page-header"><div><h1>{{ uiText("892 备考驾驶舱") }}</h1><p>Coverage, mastery, retention and exam readiness from real records.</p></div><RouterLink class="header-action" to="/practice">Practice →</RouterLink></header><p v-if="error" class="error-state">{{ uiText(error) }}</p><div v-if="loading" class="question-skeleton">BUILDING 892 COCKPIT…</div><template v-else-if="data"><section class="official-exam-strip"><header><div><span>OFFICIAL SYLLABUS · {{ data.exam_overview.compiled_at }}</span><strong>{{ data.exam_overview.source }}</strong></div><b>{{ data.exam_overview.duration_minutes }} min · {{ data.exam_overview.total_score }} points · {{ data.exam_overview.course_weight }}</b></header><div><span v-for="item in data.exam_overview.question_structure" :key="item.label"><strong>{{ item.label }}</strong><b>{{ item.score }}{{ uiText("分") }}</b></span></div></section><section class="cockpit-diagnosis"><div><span>{{ uiText("最大漏洞") }}</span><strong>{{ data.diagnosis.largest_gap }}</strong></div><div><span>{{ uiText("投入分布") }}</span><strong>{{ data.diagnosis.allocation }}</strong></div><div><span>{{ uiText("下一步重点") }}</span><strong>{{ data.diagnosis.next_focus }}</strong></div></section><section class="cockpit-overview"><div class="cockpit-total"><span>SYLLABUS COVERAGE</span><strong>{{ data.coverage_percent }}%</strong><small>{{ data.due_count }} reviews due</small><div class="mastery-legend" aria-label="掌握度分层图例"><span><i class="seg-a" />A</span><span><i class="seg-b" />B</span><span><i class="seg-c" />C</span><span><i class="seg-d" />D</span><span><i class="seg-uncovered" />{{ uiText("未覆盖") }}</span></div></div><div v-for="course in data.courses" :key="course.code" class="cockpit-course-card"><span>{{ course.label }}</span><strong>{{ course.coverage_percent }}%</strong><small>A {{ course.counts.A }} · B {{ course.counts.B }} · C {{ course.counts.C }} · D {{ course.counts.D }}</small><div class="mastery-stacked-bar" role="img" :aria-label="`${course.label} 掌握度分布：${courseSegmentsSummary(course)}`" :title="courseSegmentsSummary(course)"><b v-for="seg in courseSegments(course)" :key="seg.key" :class="`seg-${seg.key.toLowerCase()}`" :style="{width:`${seg.percent}%`}" :title="`${seg.label}：${seg.count} 个考点 (${Math.round(seg.percent)}%)`" /></div></div></section><p class="cockpit-notice">{{ data.requirement_notice }}</p><section class="cockpit-grid"><div class="cockpit-primary"><header class="section-heading"><div><h2>{{ uiText("考纲掌握地图") }}</h2></div><small>Quick-rate A/B/C/D. Requirement and personal state are independent.</small></header><article v-for="course in data.courses" :key="course.code" class="cockpit-course"><button class="course-toggle" :aria-expanded="openCourses.has(course.code)" @click="toggleCourse(course.code)"><span>{{ course.label }}</span><small>{{ course.topics.length }} points · {{ course.coverage_percent }}%</small><b>{{ openCourses.has(course.code)?'−':'+' }}</b></button><template v-if="openCourses.has(course.code)"><div class="official-chapters"><article v-for="chapter in course.official_syllabus" :key="chapter.chapter"><strong>{{ chapter.chapter }}</strong><p v-for="item in chapter.requirements" :key="item.text"><b :class="`requirement-${item.level}`">{{ requirement(item.level) }}</b>{{ item.text }}</p></article></div><div class="topic-table"><div class="topic-row topic-head"><span>Knowledge point</span><span>Requirement</span><span>Evidence</span><span>Personal mastery</span><span>Action</span></div><div v-for="topic in course.topics" :key="topic.id" class="topic-row" :class="{due:topic.due}"><div><small>{{ topic.chapter }}</small><strong>{{ topic.title }}</strong><p v-if="topic.requirement_excerpt">{{ topic.requirement_excerpt }}</p><small v-if="topic.due" class="topic-due">{{ uiText("到期复习") }}</small></div><span class="requirement" :class="`requirement-${topic.requirement}`">{{ requirement(topic.requirement) }}</span><span class="evidence">{{ topic.attempts }} {{ uiText("attempts") }}<small>{{ topic.accuracy===null?'No score':`${topic.accuracy}% correct` }}</small></span><div class="grade-switch"><button v-for="grade in (['A','B','C','D'] as Grade[])" :key="grade" :class="[`grade-${grade.toLowerCase()}`,{active:topic.grade===grade}]" :aria-pressed="topic.grade===grade" :aria-label="`${topic.title} · ${grade}`" :disabled="saving===topic.id" @click="setGrade(topic,grade)">{{ grade }}</button></div><RouterLink v-if="topic.representative_question_uuid" :to="`/practice/${topic.representative_question_uuid}?from=cockpit`">Practice →</RouterLink><span v-else>—</span></div></div></template></article></div><aside><section class="cockpit-recommend"><header><h2>{{ uiText("今日学习建议") }}</h2></header><article v-for="item in data.recommendations" :key="item.id"><div><span>{{ item.course }}</span><b :class="`grade-${item.grade.toLowerCase()}`">{{ item.grade }}</b></div><strong>{{ item.title }}</strong><p>{{ item.reason }}</p><RouterLink v-if="item.representative_question_uuid" :to="`/practice/${item.representative_question_uuid}?from=cockpit`">Start representative question →</RouterLink></article><p v-if="!data.recommendations.length" class="empty-state">No evidence-backed task yet.</p></section><section class="cockpit-types"><header><h2>{{ uiText("题型能力") }}</h2></header><div v-for="item in data.type_stats" :key="item.type"><strong>{{ item.type.replaceAll('_',' ') }}</strong><span>{{ item.count }} {{ uiText("attempts") }}</span><span>{{ item.accuracy===null?'—':`${item.accuracy}%` }}</span><span>{{ duration(item.average_time_seconds) }}</span></div><p v-if="!data.type_stats.length">Complete questions to build evidence.</p></section></aside></section></template></section></template>
<style scoped>
.cockpit-page { min-width:0; } .cockpit-page .eyebrow { display:none; }
.official-exam-strip { padding:16px 0; margin:0 0 16px; border:0; border-block:1px solid var(--border-subtle); border-radius:0; background:transparent; }
.official-exam-strip > header { display:flex; justify-content:space-between; align-items:start; gap:16px; padding:0 0 12px; border:0; }
.official-exam-strip header span { color:var(--text-secondary); font-size:12px; } .official-exam-strip header strong { margin-top:4px; display:block; font-size:14px; } .official-exam-strip header > b { font-size:13px; color:var(--text-secondary); font-weight:500; }
.official-exam-strip > div { display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,160px),1fr)); gap:12px; }
.official-exam-strip > div span { display:flex; align-items:baseline; justify-content:space-between; gap:8px; padding:0; border:0; } .official-exam-strip > div strong { font-size:13px; color:var(--text-secondary); } .official-exam-strip > div b { font-size:14px; font-variant-numeric:tabular-nums; }
.cockpit-diagnosis { display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,220px),1fr)); gap:16px; border:0; }
.cockpit-diagnosis > div { min-width:0; padding:12px 0; border:0; } .cockpit-diagnosis span,.cockpit-overview span { display:block; color:var(--text-secondary); font-size:12px; letter-spacing:0; }
.cockpit-diagnosis strong { display:block; margin-top:8px; color:var(--text-primary); font-size:14px; line-height:1.6; overflow-wrap:anywhere; }
.cockpit-overview { display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,150px),1fr)); gap:16px; padding:16px 0; border-block:1px solid var(--border-subtle); }
.cockpit-overview > div { min-width:0; padding:0; border:0; } .cockpit-overview strong { display:block; margin:8px 0; color:var(--text-primary); font-size:28px; font-weight:600; font-family:inherit; font-variant-numeric:tabular-nums; }
.cockpit-overview small { display:block; margin:4px 0; color:var(--text-secondary); font-size:12px; white-space:normal; overflow-wrap:anywhere; }
.mastery-legend { display:flex; flex-wrap:wrap; gap:6px 10px; margin-top:8px; font-size:11px; color:var(--text-secondary); }
.mastery-legend span { display:inline-flex; align-items:center; gap:4px; }
.mastery-legend i { width:8px; height:8px; border-radius:2px; display:inline-block; }
.mastery-stacked-bar { display:flex; gap:1px; height:8px; margin-top:8px; border-radius:4px; overflow:hidden; background:var(--border-subtle); }
.mastery-stacked-bar b { display:block; height:100%; min-width:0; transition:width .2s ease; }
.seg-a { background:var(--status-success, #2e7d32); }
.seg-b { background:var(--status-info, #1d4ed8); }
.seg-c { background:var(--status-review, #c69b46); }
.seg-d { background:var(--status-danger, #c62828); }
.seg-uncovered { background:var(--border-default, #999); opacity:.55; }
.cockpit-notice { margin:12px 0 24px; color:var(--text-secondary); font-size:13px; line-height:1.6; }
.cockpit-grid { display:grid; grid-template-columns:minmax(0,1fr) minmax(240px,280px); gap:24px; align-items:start; }
.cockpit-primary { min-width:0; container-type:inline-size; } .cockpit-grid > aside { min-width:0; position:static; }
.section-heading { display:flex; justify-content:space-between; align-items:start; gap:12px; margin-bottom:16px; } .section-heading h2,.cockpit-recommend h2,.cockpit-types h2 { margin:0; font-size:17px; } .section-heading > small { max-width:50%; color:var(--text-secondary); font-size:12px; line-height:1.5; }
.cockpit-course { border-top:1px solid var(--border-subtle); } .course-toggle { display:flex; align-items:center; gap:12px; width:100%; min-height:52px; padding:12px 0; color:var(--text-primary); background:transparent; border:0; font-size:16px; text-align:left; cursor:pointer; } .course-toggle > small { margin-left:auto; font-size:12px; color:var(--text-secondary); } .course-toggle > b { font-weight:400; }
.official-chapters { padding:0; background:transparent; border:0; } .official-chapters article { margin:12px 0; } .official-chapters strong { font-size:14px; } .official-chapters p { margin:8px 0; font-size:13px; color:var(--text-secondary); line-height:1.6; } .official-chapters b { display:inline; padding:0; margin-right:8px; background:transparent; color:var(--text-primary); font-size:12px; }
.topic-table { min-width:0; overflow:visible; } .topic-row { display:grid; grid-template-columns:minmax(0,1fr) 64px 76px 188px 64px; min-width:0; min-height:60px; padding:12px 0; gap:8px; border:0; border-bottom:1px solid var(--border-subtle); font-size:13px; }
.topic-row > * { min-width:0; overflow-wrap:anywhere; } .topic-row > div:first-child strong { display:block; font-size:14px; line-height:1.5; margin-top:4px; } .topic-row > div:first-child small,.topic-row > div:first-child p,.topic-row .evidence,.topic-row .evidence small,.topic-row .requirement,.topic-row > a { font-size:12px; line-height:1.5; } .topic-row > div:first-child p { color:var(--text-secondary); margin-top:4px; } .topic-row .requirement,.topic-row .evidence { display:block; color:var(--text-secondary); } .topic-row .evidence small { display:block; } .topic-head { color:var(--text-secondary); font-size:12px; background:transparent; }
.topic-row.due { box-shadow:none; } .topic-row .topic-due { display:block; margin-top:4px; color:var(--status-review); font-size:12px; }
.grade-switch { display:grid; grid-template-columns:repeat(4,minmax(0,1fr)); gap:4px; padding:0; border:0; background:var(--surface-subtle); border-radius:6px; }
.grade-switch button { min-width:0; width:44px; min-height:44px; padding:4px; height:auto; border:0; border-radius:4px; font-size:14px; color:var(--text-secondary); background:transparent; cursor:pointer; }
.grade-switch button.active { color:var(--text-primary); background:var(--surface-selected); font-weight:600; }
.cockpit-recommend,.cockpit-types { padding:0; border:0; border-radius:0; background:transparent; }
.cockpit-recommend > header,.cockpit-types > header { padding:0 0 12px; border:0; } .cockpit-recommend article { padding:12px 0; border-top:1px solid var(--border-subtle); border-bottom:0; } .cockpit-recommend article > div { display:flex; justify-content:space-between; } .cockpit-recommend article > div span,.cockpit-recommend article > div b { font-size:12px; }
.cockpit-recommend article > strong { display:block; margin-top:8px; font-size:14px; line-height:1.5; overflow-wrap:anywhere; } .cockpit-recommend article p { margin:8px 0; color:var(--text-secondary); font-size:13px; line-height:1.6; } .cockpit-recommend article a { display:inline-flex; align-items:center; min-height:44px; margin:0; color:var(--accent-ink); font-size:13px; }
.cockpit-types { margin-top:24px; } .cockpit-types > div { display:grid; grid-template-columns:minmax(0,1fr) repeat(3,auto); align-items:center; gap:8px; min-height:48px; padding:8px 0; border:0; border-top:1px solid var(--border-subtle); font-size:12px; } .cockpit-types > p { padding:8px 0; font-size:13px; color:var(--text-secondary); }
@container(max-width:720px) { .topic-row { grid-template-columns:minmax(0,1fr) 188px; gap:8px 12px; } .topic-row > div:first-child { grid-column:1/-1; } .topic-row .grade-switch { grid-column:2; grid-row:2/4; } .topic-row > a { grid-column:1/-1; min-height:36px; display:flex; align-items:center; } .topic-head { display:none; } }
@media(max-width:1199px) { .cockpit-grid { grid-template-columns:minmax(0,1fr); } .cockpit-grid > aside { display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); gap:24px; order:0; } .cockpit-types { margin-top:0; } }
@media(max-width:600px) { .official-exam-strip > header { flex-direction:column; } .cockpit-grid > aside { grid-template-columns:minmax(0,1fr); } .section-heading { flex-direction:column; } .section-heading > small { max-width:100%; } }
</style>
