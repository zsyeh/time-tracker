<script setup lang="ts">
import { computed } from 'vue'
import { useAccountPreferences } from '../../shared/preferences/store'
import PreferenceSyncStatus from '../../shared/ui/PreferenceSyncStatus.vue'
import type { HeatmapDay, SprintProgress } from '../types'

const props = defineProps<{ progress: SprintProgress | null | undefined; today: string; heatmap?: HeatmapDay[] }>()
const emit = defineEmits<{ changed: [] }>()
const preferences = useAccountPreferences()
const minutes = (value: number) => {
  const n = Math.max(0, Math.floor(value))
  return `${Math.floor(n / 60)}小时${n % 60}分`
}
const fill = (value: number) => `${Math.max(0, Math.min(100, value))}%`

function stackedSegments(base: number, extra: number, target: number) {
  const safeBase = Math.max(0, base)
  const safeExtra = Math.max(0, extra)
  const safeTarget = Math.max(1, target)
  if (safeExtra <= 0) {
    return { base: fill((safeBase / safeTarget) * 100), extra: '0%' }
  }
  const denom = Math.max(safeTarget, safeBase + safeExtra)
  return {
    base: fill((safeBase / denom) * 100),
    extra: fill((safeExtra / denom) * 100),
  }
}

function parseIsoUtc(dateText: string): number | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateText)
  if (!match) return null
  return Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]))
}

function formatIsoUtc(ms: number): string {
  const d = new Date(ms)
  const y = d.getUTCFullYear()
  const m = String(d.getUTCMonth() + 1).padStart(2, '0')
  const day = String(d.getUTCDate()).padStart(2, '0')
  return `${y}-${m}-${day}`
}

const dailyTargetMinutes = computed(() => props.progress?.daily_target_minutes || 681)

const todayTotalSegments = computed(() => {
  const p = props.progress
  if (!p) return { base: '0%', extra: '0%' }
  const base = Math.max(0, p.today.actual_minutes - p.today.extra_minutes)
  return stackedSegments(base, p.today.extra_minutes, dailyTargetMinutes.value)
})

interface SprintDayBar {
  date: string
  shortDate: string
  dayNumber: number
  minutes: number
  hit: boolean
  isToday: boolean
  isFuture: boolean
}

const sprintDays = computed<SprintDayBar[]>(() => {
  const p = props.progress
  if (!p?.start_date) return []
  const startMs = parseIsoUtc(p.start_date)
  if (startMs === null) return []
  const endMs = p.end_date ? parseIsoUtc(p.end_date) : null
  const totalDays = endMs !== null && endMs >= startMs
    ? Math.min(40, Math.round((endMs - startMs) / 86400000) + 1)
    : Math.max(1, Math.min(40, p.days || 20))
  const byDate = new Map<string, HeatmapDay>()
  for (const row of props.heatmap || []) byDate.set(row.date, row)
  const target = dailyTargetMinutes.value
  const list: SprintDayBar[] = []
  for (let i = 0; i < totalDays; i++) {
    const date = formatIsoUtc(startMs + i * 86400000)
    const heat = byDate.get(date)
    const isToday = date === props.today
    const isFuture = date > props.today
    const rawMinutes = heat ? Math.max(0, Math.floor(heat.minutes)) : 0
    const netMinutes = isToday ? Math.max(rawMinutes, Math.floor(p.today.actual_minutes)) : rawMinutes
    list.push({
      date,
      shortDate: date.slice(5),
      dayNumber: i + 1,
      minutes: netMinutes,
      hit: !isFuture && netMinutes >= target,
      isToday,
      isFuture,
    })
  }
  return list
})

const hitDaysCount = computed(() => sprintDays.value.filter(day => day.hit).length)
const maxSprintBarMinutes = computed(() => Math.max(dailyTargetMinutes.value, ...sprintDays.value.map(day => day.minutes), 1))
const targetLinePercent = computed(() => Math.round((dailyTargetMinutes.value / maxSprintBarMinutes.value) * 100))

async function change(mode: 'standard' | 'sprint20', start = preferences.values['timer.goal_plan'].start_date) {
  preferences.set('timer.goal_plan', { mode, start_date: start || props.today })
  await preferences.flush()
  emit('changed')
}
function selectMode(event: Event) {
  const mode = (event.target as HTMLSelectElement).value as 'standard' | 'sprint20'
  void change(mode, mode === 'sprint20' && preferences.values['timer.goal_plan'].mode !== 'sprint20' ? props.today : undefined)
}
</script>
<template>
<section class="sprint-section" aria-label="每日学习目标配置">
 <header class="sprint-header"><h2>{{ progress?.name || '每日学习目标' }}</h2><div class="plan-controls"><label>目标模式<select :value="preferences.values['timer.goal_plan'].mode" @change="selectMode"><option value="standard">原有目标</option><option value="sprint20">考研最后20天冲刺</option></select></label><label v-if="preferences.values['timer.goal_plan'].mode==='sprint20'">起始日期<input type="date" :value="preferences.values['timer.goal_plan'].start_date" @change="change('sprint20',($event.target as HTMLInputElement).value)" /></label></div></header>
 <PreferenceSyncStatus />
 <template v-if="progress">
  <div class="sprint-summary"><div><span>今日目标进度</span><strong>{{ minutes(progress.today.credited_minutes) }} <small>/ 11小时21分</small></strong></div><b>{{ progress.today.completion_percent }}%</b><span>还差 {{ minutes(progress.today.remaining_minutes) }}</span></div>
  <div class="goal-track" role="progressbar" aria-label="当天总目标完成进度" aria-valuemin="0" aria-valuemax="100" :aria-valuenow="Math.min(100,progress.today.completion_percent)">
   <i class="bar-base" :style="{width: progress.today.extra_minutes > 0 ? todayTotalSegments.base : fill(progress.today.completion_percent)}" />
   <i v-if="progress.today.extra_minutes > 0" class="bar-extra" :style="{width: todayTotalSegments.extra}" :title="`额外任务 ${minutes(progress.today.extra_minutes)}`" />
  </div>
  <p class="goal-note">今日实际净学习 {{ minutes(progress.today.actual_minutes) }} · 其中额外任务 {{ minutes(progress.today.extra_minutes) }}。各科超额独立保留，不抵扣其他科目。</p>
  <div class="sprint-subjects">
   <article v-for="row in progress.today.subjects" :key="row.subject" :data-subject="row.subject">
    <header><h3><i class="subject-swatch" aria-hidden="true" />{{ row.label }}</h3><b>{{ row.completion_percent }}%</b></header>
    <dl><div><dt>目标</dt><dd>{{ minutes(row.target_minutes) }}</dd></div><div><dt>实际净学习</dt><dd>{{ minutes(row.actual_minutes) }}</dd></div><div><dt>剩余基础目标</dt><dd>{{ minutes(row.remaining_minutes) }}</dd></div></dl>
    <div class="goal-track subject-goal-track" role="progressbar" :aria-label="`${row.label}目标进度`" aria-valuemin="0" aria-valuemax="100" :aria-valuenow="Math.min(100,row.completion_percent)">
     <i class="bar-base" :style="{width: row.extra_minutes > 0 ? stackedSegments(row.base_minutes, row.extra_minutes, row.target_minutes).base : fill(row.completion_percent)}" :title="`基础 ${minutes(row.base_minutes)}`" />
     <i v-if="row.extra_minutes > 0" class="bar-extra" :style="{width: stackedSegments(row.base_minutes, row.extra_minutes, row.target_minutes).extra}" :title="`额外 ${minutes(row.extra_minutes)}`" />
    </div>
    <p class="goal-note">{{ row.task }}</p><p v-if="row.extra_minutes>0" class="goal-note extra-legend"><i class="swatch-base" aria-hidden="true" />基础 {{ minutes(row.base_minutes) }} · <i class="swatch-extra" aria-hidden="true" />额外 {{ minutes(row.extra_minutes) }}（不计基础目标）</p>
   </article>
  </div>
  <div class="sprint-cumulative">
   <header><h3>20天累计学习进度</h3><span>第 {{ progress.day_index }} / 20 天 · {{ progress.start_date }} — {{ progress.end_date }}</span></header>
   <div class="sprint-summary"><strong>{{ minutes(progress.cumulative.credited_minutes) }} <small>/ 227小时</small></strong><b>{{ progress.cumulative.completion_percent }}%</b></div>
   <div class="goal-track" role="progressbar" aria-label="20天累计学习进度" aria-valuemin="0" aria-valuemax="100" :aria-valuenow="Math.min(100,progress.cumulative.completion_percent)"><i class="bar-base" :style="{width:fill(progress.cumulative.completion_percent)}" /></div>
   <div v-if="sprintDays.length" class="sprint-milestone-strip">
    <div class="milestone-header">
     <span>20天每日净学习达标条</span>
     <strong>达标 {{ hitDaysCount }} / {{ sprintDays.length }} 天 · 日目标 {{ dailyTargetMinutes }}m ({{ minutes(dailyTargetMinutes) }})</strong>
    </div>
    <div class="sprint-daily-chart" role="img" :aria-label="`20天冲刺每日净学习柱状图，达标 ${hitDaysCount} 天，日目标 ${dailyTargetMinutes} 分钟`">
     <div class="sprint-target-line" :style="{ bottom: `${targetLinePercent}%` }"><span>{{ dailyTargetMinutes }}m</span></div>
     <div
      v-for="day in sprintDays"
      :key="day.date"
      class="sprint-day-col"
      :class="{ 'is-today': day.isToday, 'is-hit': day.hit, 'is-future': day.isFuture }"
      :data-date="day.date"
      :title="`${day.date}（第${day.dayNumber}天）· ${day.isFuture ? '未开始' : `${minutes(day.minutes)} (${day.minutes}m) · ${day.hit ? '已达标' : `差 ${dailyTargetMinutes - day.minutes}m`}`}`"
     >
      <div class="sprint-day-bar-wrap">
       <i class="sprint-day-bar" :style="{ height: day.isFuture ? '0%' : fill((day.minutes / maxSprintBarMinutes) * 100) }" />
      </div>
      <span class="sprint-day-label">{{ day.isToday ? '今' : day.dayNumber }}</span>
     </div>
    </div>
   </div>
   <p class="goal-note">实际净学习 {{ minutes(progress.cumulative.actual_minutes) }} · 额外 {{ minutes(progress.cumulative.extra_minutes) }} · 完整达标 {{ progress.cumulative.completed_days }} 天。逐日、逐科核算，不用某一天的超额补其他天。</p>
  </div>
  <p class="goal-note">英语作文及各科错题订正为额外任务：使用对应任务预设或“冲刺额外任务”标签，计入实际总时长。暂停与休息不计时，运行中进度每30秒刷新。</p>
 </template>
</section>
</template>
<style scoped>
.sprint-section{padding:20px 2px;border-bottom:1px solid var(--border-subtle);min-width:0}
.sprint-header,.sprint-subjects header,.sprint-cumulative header{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap}
h2{font-size:18px;margin:0}
h3{font-size:15px;margin:0;display:inline-flex;align-items:center;gap:7px}
.plan-controls{display:flex;gap:12px;flex-wrap:wrap}
.plan-controls label{display:flex;align-items:center;gap:8px;font-size:12px;color:var(--text-secondary)}
select,input{min-height:36px;max-width:100%;font:inherit;color:var(--text-primary);background:var(--bg-surface);border:1px solid var(--border-subtle);border-radius:6px;padding:4px 8px}
.sprint-summary{display:flex;align-items:baseline;gap:12px;justify-content:space-between;flex-wrap:wrap;margin:16px 0 8px}
.sprint-summary>div{display:grid;gap:4px}
.sprint-summary strong{font-size:24px;font-variant-numeric:tabular-nums}
.sprint-summary small{font-size:14px;font-weight:400;color:var(--text-secondary)}
.goal-track{display:flex;height:8px;overflow:hidden;background:var(--surface-hover,var(--bg-sidebar));border-radius:4px}
.goal-track i{display:block;height:100%;transition:width .2s ease}
.goal-track .bar-base{background:var(--subject-color,var(--accent-ink,var(--accent)))}
.goal-track .bar-extra{background:repeating-linear-gradient(-45deg,color-mix(in srgb,var(--subject-color,var(--accent-ink,var(--accent))) 58%,transparent) 0 4px,color-mix(in srgb,var(--subject-color,var(--accent-ink,var(--accent))) 24%,transparent) 4px 8px)}
.subject-swatch{width:8px;height:8px;border-radius:50%;background:var(--subject-color,var(--accent));display:inline-block;flex:none}
[data-subject="math"]{--subject-color:var(--subject-math)}
[data-subject="major"]{--subject-color:var(--subject-major)}
[data-subject="english"]{--subject-color:var(--subject-english)}
[data-subject="training"]{--subject-color:var(--subject-training)}
.extra-legend{display:flex;align-items:center;flex-wrap:wrap;gap:4px}
.swatch-base,.swatch-extra{width:10px;height:6px;border-radius:2px;display:inline-block}
.swatch-base{background:var(--subject-color,var(--accent))}
.swatch-extra{background:repeating-linear-gradient(-45deg,color-mix(in srgb,var(--subject-color,var(--accent)) 60%,transparent) 0 3px,color-mix(in srgb,var(--subject-color,var(--accent)) 22%,transparent) 3px 6px)}
.goal-note{font-size:12px;color:var(--text-secondary);line-height:1.6;margin:8px 0}
.sprint-subjects{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:24px;margin:24px 0}
.sprint-subjects article{min-width:0}
.sprint-subjects dl{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;margin:12px 0}
.sprint-subjects dt{font-size:12px;color:var(--text-secondary)}
.sprint-subjects dd{margin:4px 0;font-size:14px;font-variant-numeric:tabular-nums;overflow-wrap:anywhere}
.sprint-cumulative{padding-top:16px;border-top:1px solid var(--border-subtle)}
.sprint-cumulative header span{font-size:12px;color:var(--text-secondary)}
.sprint-milestone-strip{margin:16px 0 8px;padding:12px;border:1px solid var(--border-subtle);border-radius:8px;background:var(--bg-surface)}
.milestone-header{display:flex;align-items:baseline;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-bottom:10px;font-size:12px;color:var(--text-secondary)}
.milestone-header strong{color:var(--text-primary);font-weight:600;font-variant-numeric:tabular-nums}
.sprint-daily-chart{position:relative;display:grid;grid-template-columns:repeat(20,minmax(0,1fr));gap:4px;align-items:end;height:86px;padding-top:16px}
.sprint-target-line{position:absolute;left:0;right:0;border-top:1px dashed color-mix(in srgb,var(--status-success,#348858) 70%,var(--border-default));pointer-events:none;z-index:2}
.sprint-target-line span{position:absolute;right:2px;top:-15px;font-size:10px;color:var(--status-success,#348858);background:var(--bg-surface);padding:0 3px;border-radius:3px;font-variant-numeric:tabular-nums}
.sprint-day-col{display:flex;flex-direction:column;align-items:center;gap:4px;height:100%;min-width:0}
.sprint-day-bar-wrap{flex:1;width:100%;display:flex;align-items:flex-end;justify-content:center;background:color-mix(in srgb,var(--border-subtle) 55%,transparent);border-radius:3px;overflow:hidden;position:relative}
.sprint-day-bar{display:block;width:100%;min-height:0;border-radius:3px 3px 0 0;background:color-mix(in srgb,var(--accent-ink,var(--accent)) 68%,var(--bg-surface));transition:height .2s ease}
.sprint-day-col.is-hit .sprint-day-bar{background:var(--status-success,#2e7d32)}
.sprint-day-col.is-future .sprint-day-bar-wrap{background:transparent;border:1px dashed var(--border-subtle)}
.sprint-day-col.is-today .sprint-day-bar-wrap{outline:2px solid var(--accent-ink,var(--accent));outline-offset:1px}
.sprint-day-label{font-size:10px;line-height:1;color:var(--text-tertiary);font-variant-numeric:tabular-nums}
.sprint-day-col.is-today .sprint-day-label{color:var(--accent-ink,var(--accent));font-weight:700}
@media(max-width:640px){
 .sprint-subjects{grid-template-columns:minmax(0,1fr);gap:20px}
 .sprint-summary strong{font-size:21px}
 .sprint-header{align-items:flex-start;flex-direction:column}
 .plan-controls{width:100%;gap:8px}
 .plan-controls label{flex-wrap:wrap}
 .sprint-daily-chart{gap:2px}
 .sprint-day-label{font-size:9px}
}
@media(prefers-reduced-motion:reduce){.goal-track i,.sprint-day-bar{transition:none}}
</style>
