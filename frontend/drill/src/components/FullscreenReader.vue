<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import MarkdownAnswer from './MarkdownAnswer.vue'
import ReaderPracticeActions from './ReaderPracticeActions.vue'
import type { ReaderPracticeAction, ReaderPracticeControls } from '../lib/readerPractice'
import type { StudyShortcut } from '../lib/studyShortcuts'
import { typeText } from '../lib/examTypes'
import {
  cycleScanFilter,
  scanFilter,
  scanFilterClass,
  scanFilterLabel,
  setSplitMode,
  splitMode,
} from '../lib/readerUiPreferences'

type Page = { src: string; width?: number; height?: number }
const props = defineProps<{
  title: string
  positionLabel?: string
  images: Page[]
  markdown?: string
  secondaryTitle?: string
  secondaryImages?: Page[]
  secondaryMarkdown?: string
  canSplit?: boolean
  prepare?: () => Promise<void>
  controls?: ReaderPracticeControls
  hideTrigger?: boolean
  contentKey?: string
  pending?: boolean
  syncing?: boolean
  retryable?: boolean
}>()
const emit = defineEmits<{
  opened: []
  closed: []
  action: [action: ReaderPracticeAction]
  retry: []
  splitChange: [active: boolean]
}>()

const MIN_ZOOM = 50
const MAX_ZOOM = 350
const SPLIT_MIN_WIDTH = 900

const dialog = ref<HTMLDialogElement | null>(null)
const scroller = ref<HTMLElement | null>(null)
const opened = ref(false)
const loading = ref(false)
const loadError = ref('')
const toast = ref(''), shortcut = ref('')
const viewportWidth = ref(typeof window !== 'undefined' ? window.innerWidth : 1024)
let toastTimer = 0, shortcutTimer = 0

function updateViewportWidth() {
  if (typeof window !== 'undefined') viewportWidth.value = window.innerWidth
}
onMounted(() => {
  updateViewportWidth()
  window.addEventListener('resize', updateViewportWidth)
})

const splitAvailable = computed(() => Boolean(props.canSplit) && viewportWidth.value >= SPLIT_MIN_WIDTH)
const splitActive = computed(() => splitAvailable.value && splitMode.value)
const activeScanClass = computed(() => scanFilterClass(scanFilter.value))
const activeScanLabel = computed(() => scanFilterLabel(scanFilter.value))
const resolvedSecondaryImages = computed(() => props.secondaryImages || [])
const resolvedSecondaryTitle = computed(() => props.secondaryTitle || typeText('参考答案', 'Answer'))

watch([opened, splitActive], ([isOpen, isSplit], [wasOpen, wasSplit]) => {
  if (!isOpen) return
  if (isSplit !== wasSplit || !wasOpen) {
    emit('splitChange', isSplit)
  }
})

function clearFeedback() {
  window.clearTimeout(toastTimer); window.clearTimeout(shortcutTimer)
  toast.value = ''; shortcut.value = ''
}
function showFeedback(message: string) {
  window.clearTimeout(toastTimer)
  if (!opened.value || !message) return
  toast.value = message
  toastTimer = window.setTimeout(() => { toast.value = '' }, 1200)
}
function flashShortcut(action: StudyShortcut) {
  if (!opened.value) return
  const keys: Record<StudyShortcut, string> = { previous:'←',next:'→',favorite:'F',review:'N',mastered:'M',undo:'U',answer:'A',preview:'Q',fullscreen:'P',exit:'X' }
  shortcut.value = keys[action]
  window.clearTimeout(shortcutTimer)
  shortcutTimer = window.setTimeout(() => { shortcut.value = '' }, 420)
  const button = dialog.value?.querySelector<HTMLButtonElement>(`[data-action="${action}"]`)
  if (button?.animate && !window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) {
    button.getAnimations().forEach(animation => animation.cancel())
    button.animate([{ backgroundColor:'transparent' },{ backgroundColor:'rgba(128,128,128,.18)' },{ backgroundColor:'transparent' }], {duration:420,easing:'ease-in-out'})
  }
}
watch(() => props.controls?.feedback, message => { if (message) showFeedback(message) })

const zoom = ref(100)
const page = ref(1)
const failed = ref<Record<number, boolean>>({})
const retries = ref<Record<number, number>>({})
const secondaryFailed = ref<Record<number, boolean>>({})
const secondaryRetries = ref<Record<number, number>>({})
const label = computed(() => `${typeText('全屏阅读', 'Read full screen')} · ${props.title}`)
let previousOverflow: string | null = null
let opener: HTMLElement | null = null
let loadSequence = 0

watch(() => props.contentKey, () => {
  loadSequence += 1
  page.value = 1
  failed.value = {}; retries.value = {}
  secondaryFailed.value = {}; secondaryRetries.value = {}
  loadError.value = ''; loading.value = false
  if (scroller.value) {
    scroller.value.scrollTop = 0; scroller.value.scrollLeft = 0
    scroller.value.querySelectorAll<HTMLElement>('.reader-split-pane').forEach((pane) => {
      pane.scrollTop = 0; pane.scrollLeft = 0
    })
  }
}, { flush: 'post' })

function restore() {
  clearFeedback()
  loadSequence += 1
  const wasOpen = opened.value
  opened.value = false
  if (previousOverflow !== null) document.body.style.overflow = previousOverflow
  previousOverflow = null
  if (wasOpen) {
    emit('closed')
    if (opener?.isConnected) opener.focus({ preventScroll: true })
  }
}
async function open() {
  updateViewportWidth()
  if (opened.value) { await nextTick(); await loadContent(); return }
  opener = document.activeElement as HTMLElement | null
  zoom.value = 100; page.value = 1
  failed.value = {}; retries.value = {}
  secondaryFailed.value = {}; secondaryRetries.value = {}
  opened.value = true
  await nextTick()
  if (!dialog.value?.isConnected) return
  previousOverflow = document.body.style.overflow
  document.body.style.overflow = 'hidden'
  dialog.value.showModal()
  emit('opened')
  await loadContent()
}
async function loadContent() {
  if (!props.prepare) return
  const sequence = ++loadSequence
  loading.value = true; loadError.value = ''
  try { await props.prepare() } catch (reason) {
    if (sequence === loadSequence) loadError.value = reason instanceof Error ? reason.message : typeText('加载失败', 'Failed to load')
  } finally { if (sequence === loadSequence) loading.value = false }
}
function close() { dialog.value?.close(); restore() }
// Native close events are queued; a previous close must not reset a reopened reader.
function nativeClosed() { if (!dialog.value?.open) restore() }

async function setZoom(value: number, anchor?: { clientX: number; clientY: number }, container?: HTMLElement | null) {
  const root = container || scroller.value
  const doc = root?.querySelector<HTMLElement>('.reader-document')
  const previousZoom = zoom.value || 100
  const previousWidth = doc?.getBoundingClientRect().width || 0
  const rect = root?.getBoundingClientRect()
  const offsetX = root ? (anchor && rect ? anchor.clientX - rect.left : root.clientWidth / 2) : 0
  const offsetY = root ? (anchor && rect ? anchor.clientY - rect.top : root.clientHeight / 2) : 0
  const contentX = root ? root.scrollLeft + offsetX : 0
  const contentY = root ? root.scrollTop + offsetY : 0
  const clamped = Math.round(Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, value)))
  zoom.value = clamped
  await nextTick()
  if (root && doc) {
    const newWidth = doc.getBoundingClientRect().width || 0
    const ratio = previousWidth > 1 && newWidth > 0 ? newWidth / previousWidth : clamped / previousZoom
    root.scrollLeft = Math.max(0, contentX * ratio - offsetX)
    root.scrollTop = Math.max(0, contentY * ratio - offsetY)
  }
}

function toggleScanFilter() {
  const next = cycleScanFilter()
  showFeedback(`${typeText('护眼模式', 'Eye-care')}: ${scanFilterLabel(next)}`)
}

function toggleSplit() {
  if (!splitAvailable.value) return
  const next = !splitMode.value
  setSplitMode(next)
  showFeedback(next ? typeText('已开启题答分屏', 'Split view enabled') : typeText('已关闭题答分屏', 'Split view closed'))
}

// Touch pinch-zoom and touch double-tap zoom (100% <-> 200%)
let pinchActive = false
let pinchStartDistance = 0
let pinchStartZoom = 100
let pinchContainer: HTMLElement | null = null
let touchStartPoint: { x: number; y: number; time: number } | null = null
let touchMoved = false
let lastTap: { time: number; x: number; y: number } | null = null

function touchDistance(t1: Touch, t2: Touch) {
  return Math.hypot(t1.clientX - t2.clientX, t1.clientY - t2.clientY)
}

function resolveScrollContainer(target: EventTarget | null): HTMLElement | null {
  if (target instanceof Element) {
    const splitPane = target.closest<HTMLElement>('.reader-split-pane')
    if (splitPane) return splitPane
  }
  return scroller.value
}

function onTouchStart(event: TouchEvent) {
  if (event.touches.length === 2) {
    const d = touchDistance(event.touches[0]!, event.touches[1]!)
    if (d > 0) {
      pinchActive = true
      pinchStartDistance = d
      pinchStartZoom = zoom.value
      pinchContainer = resolveScrollContainer(event.target)
      lastTap = null
      touchStartPoint = null
    }
    return
  }
  if (event.touches.length === 1 && !pinchActive) {
    const touch = event.touches[0]!
    touchStartPoint = { x: touch.clientX, y: touch.clientY, time: Date.now() }
    touchMoved = false
  }
}

function onTouchMove(event: TouchEvent) {
  if (pinchActive && event.touches.length === 2 && pinchStartDistance > 0) {
    event.preventDefault()
    const t1 = event.touches[0]!
    const t2 = event.touches[1]!
    const currentDistance = touchDistance(t1, t2)
    const targetZoom = Math.round(Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, pinchStartZoom * (currentDistance / pinchStartDistance))))
    if (Math.abs(targetZoom - zoom.value) >= 1) {
      const midpoint = { clientX: (t1.clientX + t2.clientX) / 2, clientY: (t1.clientY + t2.clientY) / 2 }
      void setZoom(targetZoom, midpoint, pinchContainer)
    }
    return
  }
  if (event.touches.length === 1 && touchStartPoint) {
    const touch = event.touches[0]!
    if (Math.hypot(touch.clientX - touchStartPoint.x, touch.clientY - touchStartPoint.y) > 12) {
      touchMoved = true
    }
  }
}

function onTouchEnd(event: TouchEvent) {
  if (pinchActive) {
    if (event.touches.length < 2) {
      pinchActive = false
      pinchStartDistance = 0
      pinchContainer = null
      lastTap = null
    }
    return
  }
  if (event.type !== 'touchend' || event.touches.length > 0 || event.changedTouches.length !== 1 || touchMoved) {
    touchStartPoint = null
    return
  }
  const target = event.target instanceof Element ? event.target : null
  if (target?.closest('button, a, input, select, textarea')) {
    lastTap = null
    touchStartPoint = null
    return
  }
  const touch = event.changedTouches[0]!
  const now = Date.now()
  if (lastTap && now - lastTap.time <= 320 && Math.hypot(touch.clientX - lastTap.x, touch.clientY - lastTap.y) <= 36) {
    event.preventDefault()
    const nextZoom = zoom.value === 100 ? 200 : 100
    void setZoom(nextZoom, { clientX: touch.clientX, clientY: touch.clientY }, resolveScrollContainer(event.target))
    lastTap = null
  } else {
    lastTap = { time: now, x: touch.clientX, y: touch.clientY }
  }
  touchStartPoint = null
}

function keyboard(event: KeyboardEvent) {
  if (event.defaultPrevented || event.ctrlKey || event.metaKey || event.altKey) return
  const target = event.target instanceof Element ? event.target : null
  if (target?.closest('input, textarea, select, [contenteditable]')) return
  if (['+', '=', '-', '0'].includes(event.key)) {
    event.preventDefault()
    void setZoom(event.key === '0' ? 100 : zoom.value + (event.key === '-' ? -25 : 25))
    return
  }
  if (event.key.toLowerCase() === 's' && splitAvailable.value) {
    event.preventDefault()
    toggleSplit()
  }
}
function trackPage(event?: Event) {
  const root = (event?.currentTarget instanceof HTMLElement ? event.currentTarget : scroller.value)
  if (!root) return
  const top = root.getBoundingClientRect().top + root.clientHeight / 2
  const pages = [...root.querySelectorAll<HTMLElement>('[data-reader-page]')]
  const current = pages.findIndex((item) => item.getBoundingClientRect().bottom > top)
  if (current >= 0) page.value = current + 1
}
function src(item: Page, index: number, retryMap: Record<number, number> = retries.value) {
  const retry = retryMap[index]
  return item.src + (retry ? `${item.src.includes('?') ? '&' : '?'}reader_retry=${retry}` : '')
}
function retry(index: number) { retries.value[index] = (retries.value[index] || 0) + 1; failed.value[index] = false }
function retrySecondary(index: number) { secondaryRetries.value[index] = (secondaryRetries.value[index] || 0) + 1; secondaryFailed.value[index] = false }
onBeforeUnmount(() => {
  window.removeEventListener('resize', updateViewportWidth)
  clearFeedback()
  if (dialog.value?.open) dialog.value.close()
  if (previousOverflow !== null) restore()
})
defineExpose({ open, close, showFeedback, flashShortcut, isOpen: computed(() => opened.value) })
</script>

<template>
  <button v-if="!hideTrigger" type="button" class="fullscreen-trigger" :title="label" :aria-label="label" @click.stop="open">
    <svg width="15" height="15" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" aria-hidden="true"><path d="M7 3H3v4m10-4h4v4M3 13v4h4m10-4v4h-4" /></svg>
  </button>
  <Teleport to="body">
    <dialog ref="dialog" class="fullscreen-reader" :aria-label="title" @close="nativeClosed" @keydown="keyboard">
      <template v-if="opened">
        <header class="reader-toolbar" :class="{ 'has-practice-controls': controls }">
          <strong>{{ title }}</strong>
          <span v-if="positionLabel" class="reader-position">{{ positionLabel }}</span>
          <span v-if="$slots.timer" class="reader-timer" role="timer"><slot name="timer" /></span>
          <slot name="actions" />
          <ReaderPracticeActions v-if="controls" :controls="controls" @action="emit('action', $event)" />
          <span v-if="images.length > 1" class="reader-count">{{ page }} / {{ images.length }}</span>
          <button
            type="button"
            class="reader-filter-toggle"
            :class="{ active: scanFilter !== 'off' }"
            :data-scan-filter="scanFilter"
            :aria-label="`${typeText('护眼滤镜', 'Eye-care filter')}: ${activeScanLabel}`"
            :title="typeText('切换扫描图护眼滤镜：原图 / 柔和纸面 / 深色反色', 'Cycle scan filter: Original / Soft paper / Dark invert')"
            @click="toggleScanFilter"
          >{{ activeScanLabel }}</button>
          <button
            v-if="splitAvailable"
            type="button"
            class="reader-split-toggle"
            :class="{ active: splitActive }"
            :aria-pressed="splitActive"
            :title="typeText('题答分屏 (S)', 'Split question & answer (S)')"
            @click="toggleSplit"
          >{{ typeText('题答分屏 (S)', 'Split (S)') }}</button>
          <div class="reader-zoom">
            <button type="button" :aria-label="typeText('缩小', 'Zoom out')" :disabled="zoom <= MIN_ZOOM" @click="setZoom(zoom - 25)">−</button>
            <button type="button" :title="typeText('恢复适合宽度', 'Fit to width')" :aria-label="typeText('恢复适合宽度', 'Fit to width')" @click="setZoom(100)">{{ zoom }}%</button>
            <button type="button" :aria-label="typeText('放大', 'Zoom in')" :disabled="zoom >= MAX_ZOOM" @click="setZoom(zoom + 25)">+</button>
          </div>
          <button type="button" class="reader-close" autofocus :aria-label="typeText('关闭全屏', 'Close full screen')" @click="close">✕</button>
        </header>
        <p v-if="controls?.error" class="reader-feedback error" role="alert">{{ controls.error }}</p>
        <Transition name="reader-toast"><p v-if="toast || shortcut" class="reader-toast" :class="{ 'is-key': !toast }" role="status" aria-live="polite">{{ toast || shortcut }}</p></Transition>
        <slot name="recovery" />
        <div class="reader-overlay-host" data-overlay-host />
        <div
          ref="scroller"
          class="reader-scroll"
          :class="{ 'is-split': splitActive }"
          tabindex="0"
          :aria-busy="pending || syncing || loading"
          @scroll.passive="trackPage"
          @touchstart.passive="onTouchStart"
          @touchmove="onTouchMove"
          @touchend="onTouchEnd"
          @touchcancel="onTouchEnd"
        >
          <template v-if="splitActive">
            <section class="reader-split-pane reader-split-primary" :aria-label="title" @scroll.passive="trackPage">
              <header class="reader-split-heading"><span>{{ title }}</span></header>
              <p v-if="pending || loading || syncing" class="reader-hint" role="status">{{ syncing ? typeText('正在同步最新掌握状态…', 'Updating progress…') : typeText('正在加载…', 'Loading…') }}</p>
              <p v-if="loadError" class="reader-hint" role="alert">{{ loadError }} <button type="button" class="reader-load-retry" @click="loadContent">{{ typeText('重试', 'Retry') }}</button></p>
              <button v-if="retryable" type="button" class="reader-retry" @click="emit('retry')">{{ typeText('重新加载此题', 'Reload question') }}</button>
              <div v-show="!pending" class="reader-document" :class="activeScanClass" :style="{ width: `${zoom}%`, maxWidth: `${12 * zoom}px` }">
                <figure v-for="(item, index) in images" :key="index" :data-reader-page="index + 1">
                  <img v-if="!failed[index]" :src="src(item, index)" :width="item.width" :height="item.height" :alt="`${title} · ${index + 1}`" :loading="index === 0 ? 'eager' : 'lazy'" decoding="async" @error="failed[index] = true" />
                  <button v-else type="button" class="reader-retry" @click="retry(index)">{{ typeText('图片加载失败，点击重试', 'Image failed to load · retry') }}</button>
                  <figcaption v-if="images.length > 1">{{ index + 1 }} / {{ images.length }}</figcaption>
                </figure>
                <MarkdownAnswer v-if="markdown" class="reader-markdown" :source="markdown" />
                <p v-if="!pending && !loading && !loadError && !retryable && !images.length && !markdown" class="reader-hint">{{ typeText('暂无可显示内容', 'No content available') }}</p>
              </div>
            </section>
            <section class="reader-split-pane reader-split-secondary" :aria-label="resolvedSecondaryTitle">
              <header class="reader-split-heading"><span>{{ resolvedSecondaryTitle }}</span></header>
              <div v-show="!pending" class="reader-document" :class="activeScanClass" :style="{ width: `${zoom}%`, maxWidth: `${12 * zoom}px` }">
                <figure v-for="(item, index) in resolvedSecondaryImages" :key="index" :data-secondary-page="index + 1">
                  <img v-if="!secondaryFailed[index]" :src="src(item, index, secondaryRetries)" :width="item.width" :height="item.height" :alt="`${resolvedSecondaryTitle} · ${index + 1}`" :loading="index === 0 ? 'eager' : 'lazy'" decoding="async" @error="secondaryFailed[index] = true" />
                  <button v-else type="button" class="reader-retry" @click="retrySecondary(index)">{{ typeText('图片加载失败，点击重试', 'Image failed to load · retry') }}</button>
                  <figcaption v-if="resolvedSecondaryImages.length > 1">{{ index + 1 }} / {{ resolvedSecondaryImages.length }}</figcaption>
                </figure>
                <MarkdownAnswer v-if="secondaryMarkdown" class="reader-markdown" :source="secondaryMarkdown" />
                <p v-if="!resolvedSecondaryImages.length && !secondaryMarkdown" class="reader-hint">{{ typeText('暂无可显示答案', 'No answer available') }}</p>
              </div>
            </section>
          </template>
          <template v-else>
            <p v-if="pending || loading || syncing" class="reader-hint" role="status">{{ syncing ? typeText('正在同步最新掌握状态…', 'Updating progress…') : typeText('正在加载…', 'Loading…') }}</p>
            <p v-if="loadError" class="reader-hint" role="alert">{{ loadError }} <button type="button" class="reader-load-retry" @click="loadContent">{{ typeText('重试', 'Retry') }}</button></p>
            <p v-if="images.length > 1" class="reader-hint">{{ typeText('多页内容，向下滑动继续查看', 'Multiple pages · scroll down to continue') }}</p>
            <p v-if="!pending && !loading && !loadError && !retryable && !images.length && !markdown" class="reader-hint">{{ typeText('暂无可显示内容', 'No content available') }}</p>
            <button v-if="retryable" type="button" class="reader-retry" @click="emit('retry')">{{ typeText('重新加载此题', 'Reload question') }}</button>
            <div v-show="!pending" class="reader-document" :class="activeScanClass" :style="{ width: `${zoom}%`, maxWidth: `${12 * zoom}px` }">
              <figure v-for="(item, index) in images" :key="index" :data-reader-page="index + 1">
                <img v-if="!failed[index]" :src="src(item, index)" :width="item.width" :height="item.height" :alt="`${title} · ${index + 1}`" :loading="index === 0 ? 'eager' : 'lazy'" decoding="async" @error="failed[index] = true" />
                <button v-else type="button" class="reader-retry" @click="retry(index)">{{ typeText('图片加载失败，点击重试', 'Image failed to load · retry') }}</button>
                <figcaption v-if="images.length > 1">{{ index + 1 }} / {{ images.length }}</figcaption>
              </figure>
              <MarkdownAnswer v-if="markdown" class="reader-markdown" :source="markdown" />
            </div>
          </template>
        </div>
        <button
          v-if="zoom !== 100"
          type="button"
          class="reader-reset-zoom"
          :aria-label="typeText('重置缩放为 100%', 'Reset zoom to 100%')"
          @click="setZoom(100)"
        >{{ typeText('重置 100%', 'Reset 100%') }} · {{ zoom }}%</button>
      </template>
    </dialog>
  </Teleport>
</template>

<style scoped>
.fullscreen-trigger { flex: none; display: inline-grid; place-items: center; width: 32px; min-height: 32px; padding: 4px; border: 0; border-radius: 6px; color: var(--text-secondary); background: transparent; cursor: pointer; }
.fullscreen-trigger:focus-visible { outline: 2px solid var(--accent-ink, var(--accent)); outline-offset: 2px; }
.fullscreen-reader { position: fixed; inset: 0; width: 100%; max-width: none; height: 100vh; height: 100dvh; max-height: none; margin: 0; padding: 0; border: 0; color: var(--text-primary); background: var(--bg-app); overflow: hidden; }
.fullscreen-reader[open] { display: flex; flex-direction: column; }
.fullscreen-reader::backdrop { background: #0009; }
.reader-toolbar { flex: none; display: flex; align-items: center; gap: 8px; min-height: 48px; padding: max(4px, env(safe-area-inset-top)) max(10px, env(safe-area-inset-right)) 4px max(10px, env(safe-area-inset-left)); border-bottom: 1px solid var(--border-subtle); background: var(--bg-surface); }
.reader-toolbar strong { min-width: 0; flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 14px; }
.reader-position { display: none; }
.reader-timer { flex: none; min-width: 4ch; white-space: nowrap; color: var(--text-secondary); font-size: 13px; font-variant-numeric: tabular-nums; }
.reader-count { flex: none; color: var(--text-secondary); font-size: 12px; font-variant-numeric: tabular-nums; }
.reader-zoom { display: flex; flex: none; gap: 4px; }
.reader-toolbar button { min-width: 32px; min-height: 32px; padding: 4px 8px; border: 0; border-radius: 6px; color: var(--text-primary); background: transparent; font-size: 13px; white-space: nowrap; cursor: pointer; }
.reader-toolbar button.active { background: var(--surface-selected, var(--bg-surface-active)); color: var(--text-primary); font-weight: 600; }
.reader-toolbar button:active:not(:disabled), .fullscreen-trigger:active { background: var(--surface-selected, var(--bg-surface-active)); }
.reader-toolbar button:focus-visible { outline: 2px solid var(--accent-ink, var(--accent)); outline-offset: 2px; }
.reader-toolbar button:disabled { opacity: .4; }
.reader-toolbar .reader-close { flex: none; min-width: 32px; }
.reader-filter-toggle, .reader-split-toggle { flex: none; }
.reader-overlay-host { position: relative; z-index: 40; flex: none; }
.reader-scroll { flex: 1 1 0; min-height: 0; overflow: auto; overscroll-behavior: contain; -webkit-overflow-scrolling: touch; padding: 12px max(10px, env(safe-area-inset-right)) max(16px, env(safe-area-inset-bottom)) max(10px, env(safe-area-inset-left)); touch-action: pan-x pan-y; }
.reader-scroll.is-split { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px; overflow: hidden; padding: 10px max(10px, env(safe-area-inset-right)) max(12px, env(safe-area-inset-bottom)) max(10px, env(safe-area-inset-left)); }
.reader-split-pane { min-width: 0; min-height: 0; overflow: auto; overscroll-behavior: contain; -webkit-overflow-scrolling: touch; padding: 8px 10px 24px; border: 1px solid var(--border-subtle); border-radius: 8px; background: var(--bg-surface); touch-action: pan-x pan-y; }
.reader-split-heading { position: sticky; top: 0; z-index: 2; margin: -8px -10px 10px; padding: 8px 12px; border-bottom: 1px solid var(--border-subtle); background: var(--bg-surface); font-size: 12px; font-weight: 600; color: var(--text-secondary); }
.reader-document { min-width: 0; margin-inline: auto; }
.reader-document figure { max-width: none; margin: 0 auto 16px; }
.reader-document img { display: block; width: 100%; height: auto; background: white; border-radius: 3px; }
.reader-document.scan-filter-soft img { filter: brightness(0.93) sepia(0.08) contrast(0.98); }
.reader-document.scan-filter-dark-invert img { filter: invert(0.90) hue-rotate(180deg) contrast(1.06); }
.reader-document figcaption, .reader-hint { color: var(--text-secondary); text-align: center; font-size: 13px; }
.reader-hint { margin: 0 0 12px; }
.reader-document figcaption { margin-top: 4px; }
.reader-markdown { max-width: none; margin: 0 auto; padding: 16px; }
.reader-retry { width: 100%; min-height: 100px; border: 1px dashed var(--border-default); border-radius: 6px; color: var(--text-primary); background: var(--bg-surface); cursor: pointer; }
.reader-reset-zoom { position: absolute; z-index: 6; right: max(16px, env(safe-area-inset-right)); bottom: calc(env(safe-area-inset-bottom) + 18px); min-height: 38px; padding: 6px 14px; border: 1px solid var(--border-default); border-radius: 999px; color: var(--text-primary); background: var(--surface-elevated, var(--bg-surface)); box-shadow: 0 4px 16px rgba(0, 0, 0, .24); font-size: 13px; font-weight: 550; font-variant-numeric: tabular-nums; cursor: pointer; }
.reader-reset-zoom:active { opacity: .85; }
.reader-toast { position:absolute; z-index:5; left:50%; bottom:calc(env(safe-area-inset-bottom) + 20px); transform:translateX(-50%); width:max-content; max-width:calc(100% - 32px); margin:0; padding:8px 12px; border-radius:8px; color:var(--text-primary); background:var(--surface-elevated, var(--bg-surface)); box-shadow:0 2px 12px #0002; font-size:13px; line-height:1.4; pointer-events:none; }
.reader-toast.is-key { color:var(--text-secondary); font-size:12px; min-width:28px; text-align:center; }
.reader-toast-enter-active { transition:opacity 100ms ease-out; }
.reader-toast-leave-active { transition:opacity 160ms ease-in; }
.reader-toast-enter-from, .reader-toast-leave-to { opacity:0; }
@media (hover: hover) {
  .fullscreen-trigger:hover { color: var(--text-primary); background: var(--surface-hover, var(--bg-sidebar)); }
  .reader-toolbar button:hover:not(:disabled) { background: var(--surface-hover, var(--bg-sidebar)); }
  .reader-reset-zoom:hover { border-color: var(--border-strong); background: var(--surface-hover, var(--bg-sidebar)); }
}
@media(prefers-reduced-motion:reduce) { .reader-toast-enter-active, .reader-toast-leave-active { transition:none; } }
.reader-feedback { flex: none; margin: 0; padding: 8px 12px; color: var(--text-primary); background: var(--bg-surface); font-size: 13px; }
.reader-feedback.error { color: var(--danger); }
@media (pointer: coarse) {
  .fullscreen-trigger { width: 44px; min-height: 44px; }
  .reader-toolbar button, .reader-toolbar .reader-close { min-width: 44px; min-height: 44px; }
  .reader-reset-zoom { min-height: 44px; padding: 8px 16px; }
}
@media (max-width: 640px) {
  .reader-toolbar { flex-wrap: wrap; }
  .reader-toolbar.has-practice-controls { gap: 4px; }
  .has-practice-controls > strong { display: none; }
  .reader-position { display: block; flex: 1 0 100%; font-size: 12px; line-height: 1.2; color: var(--text-secondary); font-variant-numeric: tabular-nums; }
  .has-practice-controls .reader-zoom { margin-left: auto; gap: 2px; }
  .has-practice-controls .reader-zoom > button { min-width: 36px; padding: 4px 6px; font-size: 12px; }
  .has-practice-controls .reader-filter-toggle { padding: 4px 6px; font-size: 12px; }
  .has-practice-controls .reader-count { flex-basis: 100%; order: 1; text-align: center; }
}
</style>
