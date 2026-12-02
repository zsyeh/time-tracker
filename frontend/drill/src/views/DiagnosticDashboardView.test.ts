// @vitest-environment jsdom
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { createApp, defineComponent, h, nextTick, type App } from 'vue'
import { createMemoryHistory, createRouter } from 'vue-router'
import DiagnosticDashboardView from './DiagnosticDashboardView.vue'
import { api } from '../lib/api'

vi.mock('../lib/api', () => ({ api: vi.fn() }))
vi.mock('echarts/core', () => ({
  use: vi.fn(),
  init: vi.fn(() => ({ setOption: vi.fn(), resize: vi.fn(), dispose: vi.fn() })),
}))
vi.mock('echarts/charts', () => ({ BarChart: {}, LineChart: {} }))
vi.mock('echarts/components', () => ({ GridComponent: {}, LegendComponent: {}, TooltipComponent: {} }))
vi.mock('echarts/renderers', () => ({ CanvasRenderer: {} }))

const payload = {
  range: { days: 7, start: '2026-11-20', end: '2026-11-26' },
  today: { new_questions: 5, review_questions: 3, first_independent_correct: 4, first_sample: 5 },
  due_count: 2,
  period_activity: { daily_unique_questions: 20, submissions: 28, unique_questions: 18, legacy_unknown_attempts: 0 },
  activity: [{ date: '2026-11-26', daily_unique_questions: 5, submissions: 7, new_questions: 3, review_questions: 2, diagnosed_questions: 5, legacy_unknown_questions: 0 }],
  metrics: {
    first_independent_accuracy: { value: 75, numerator: 15, sample: 20 },
    second_independent_accuracy: { value: 85, numerator: 17, sample: 20 },
    method_start_failure_rate: { value: 20, numerator: 4, sample: 20 },
    error_recurrence_rate: { value: 10, numerator: 1, sample: 10 },
  },
  trend: [{ date: '2026-11-26', first_independent_correct: 4, first_sample: 5, second_independent_correct: 3, second_sample: 4 }],
  error_distribution: [
    { code: 'A', label: '知识断层', count: 20 },
    { code: 'B2', label: '不会启动', count: 5 },
    { code: 'C1', label: '计算错误', count: 0 },
  ],
  courses: [
    { code: 'circuit', label: '电路原理', first_independent_accuracy: 80, first_sample: 10, method_failure_rate: 15, redo_pass_rate: 90, redo_sample: 6 },
    { code: 'signal', label: '信号与系统', first_independent_accuracy: 45, first_sample: 8, method_failure_rate: 50, redo_pass_rate: 60, redo_sample: 4 },
  ],
  repeated_topics: [],
  topic_trends: [],
  notice: '',
}

let app: App | undefined
let host: HTMLDivElement

beforeEach(() => {
  vi.clearAllMocks()
  host = document.createElement('div')
  document.body.append(host)
  vi.mocked(api).mockResolvedValue(structuredClone(payload) as never)
})
afterEach(() => {
  app?.unmount()
  app = undefined
  host.remove()
})

async function settle() {
  await nextTick()
  await Promise.resolve()
  await nextTick()
  await new Promise(resolve => setTimeout(resolve, 0))
}

it('normalizes error distribution bars by max count, updates trend heading dynamically, and renders course bullet bars', async () => {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: '/diagnostics', component: DiagnosticDashboardView },
      { path: '/progress', component: defineComponent({ render: () => h('div') }) },
      { path: '/diagnostic-queue', component: defineComponent({ render: () => h('div') }) },
    ],
  })
  await router.push('/diagnostics')
  await router.isReady()
  app = createApp(DiagnosticDashboardView)
  app.use(router).mount(host)
  await settle()

  // Normalized error distribution bars: 20/20 = 100% (80% share), 5/20 = 25% (20% share)
  const errorBars = [...host.querySelectorAll<HTMLElement>('.error-distribution > button i')]
  expect(errorBars[0]!.style.width).toBe('100%')
  expect(errorBars[1]!.style.width).toBe('25%')
  expect(errorBars[2]!.style.width).toBe('0%')
  expect(host.querySelector('.error-distribution')?.textContent).toContain('80%')
  expect(host.querySelector('.error-distribution')?.textContent).toContain('20%')

  // Dynamic timeframe heading: 7 -> 30
  expect(host.querySelector('.ability-board h3')?.textContent).toContain('7')
  const thirtyBtn = [...host.querySelectorAll<HTMLButtonElement>('.range > button')].find(b => b.textContent?.includes('30'))!
  thirtyBtn.click()
  await settle()
  expect(host.querySelector('.ability-board h3')?.textContent).toContain('30')

  // Inline bullet-bar graphics on subject capability table (2 courses * 3 metrics = 6 bullet bars)
  const bullets = host.querySelectorAll('.course-table .metric-bullet b')
  expect(bullets).toHaveLength(6)
  expect(bullets[0]!.classList.contains('tone-high')).toBe(true)
  expect(bullets[3]!.classList.contains('tone-low')).toBe(true)
})
