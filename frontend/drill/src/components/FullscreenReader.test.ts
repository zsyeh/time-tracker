// @vitest-environment jsdom
import { bindTestPreferences, clearTestPreferences } from '../../../shared/preferences/testSupport'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { createApp, h, nextTick, reactive, type App } from 'vue'
import FullscreenReader from './FullscreenReader.vue'
import { uiLanguage } from '../lib/uiPreferences'
import { READER_UI_STORAGE_KEY, reloadReaderUiPreferences } from '../lib/readerUiPreferences'
let app: App | undefined
let host: HTMLElement
const flush = async () => { await nextTick(); await nextTick() }
beforeEach(async () => { localStorage.clear(); reloadReaderUiPreferences(); await bindTestPreferences() })
afterEach(() => { app?.unmount(); host?.remove(); document.body.style.overflow = ''; vi.restoreAllMocks(); clearTestPreferences() })
async function mount(prepare?: () => Promise<void>) {
  uiLanguage.value = 'en'
  host = document.createElement('div'); document.body.append(host)
  const opened = vi.fn()
  app = createApp(FullscreenReader, { title: 'Question', prepare, images: [{ src: '/first', width: 600, height: 900 }, { src: '/second', width: 600, height: 900 }], onOpened: opened })
  const vm = app.mount(host) as unknown as { showFeedback:(message:string)=>void;flashShortcut:(action:'favorite'|'review')=>void }; await flush()
  const dialog = document.querySelector<HTMLDialogElement>('.fullscreen-reader')!
  dialog.showModal = function () { this.open = true }
  dialog.close = function () { this.open = false; this.dispatchEvent(new Event('close')) }
  return { dialog, opened, vm }
}
it('opens a modal with ordered pages, locks background scrolling and restores it on close', async () => {
  const { dialog, opened } = await mount()
  document.body.style.overflow = 'clip'
  expect(dialog.querySelectorAll('img')).toHaveLength(0)
  host.querySelector('button')!.click(); await flush()
  expect(dialog.open).toBe(true)
  expect(opened).toHaveBeenCalledOnce()
  expect(document.body.style.overflow).toBe('hidden')
  expect([...dialog.querySelectorAll('img')].map(i => i.getAttribute('src'))).toEqual(['/first', '/second'])
  expect(dialog.textContent).toContain('scroll down to continue')
  dialog.querySelector<HTMLButtonElement>('.reader-close')!.click(); await flush()
  expect(dialog.open).toBe(false)
  expect(document.body.style.overflow).toBe('clip')
  expect(dialog.querySelectorAll('img')).toHaveLength(0)
})
it('supports zoom, image retry, live language changes and cleanup during navigation', async () => {
  const { dialog } = await mount()
  host.querySelector('button')!.click(); await flush()
  dialog.querySelector('img')!.dispatchEvent(new MouseEvent('dblclick', { bubbles: true })); await flush()
  expect(dialog.querySelector<HTMLElement>('.reader-document')!.style.width).toBe('100%')
  dialog.querySelector<HTMLButtonElement>('[aria-label="Zoom in"]')!.click(); await flush()
  expect(dialog.querySelector<HTMLElement>('.reader-document')!.style.width).toBe('125%')
  dialog.querySelector('img')!.dispatchEvent(new Event('error')); await flush()
  dialog.querySelector<HTMLButtonElement>('.reader-retry')!.click(); await flush()
  expect(dialog.querySelector('img')!.getAttribute('src')).toBe('/first?reader_retry=1')
  uiLanguage.value = 'zh-CN'; await flush()
  expect(dialog.querySelector('[aria-label="关闭全屏"]')).not.toBeNull()
  app!.unmount(); app = undefined
  expect(document.body.style.overflow).toBe('')
  expect(document.querySelector('.fullscreen-reader')).toBeNull()
})

it('allows a failed lazy load to retry while the close control remains usable', async () => {
  const prepare = vi.fn().mockRejectedValueOnce(new Error('Offline')).mockResolvedValueOnce(undefined)
  const { dialog } = await mount(prepare)
  host.querySelector('button')!.click(); await flush()
  expect(dialog.querySelector('[role="alert"]')?.textContent).toContain('Offline')
  expect(dialog.querySelector('.reader-close')).not.toBeNull()
  dialog.querySelector<HTMLButtonElement>('.reader-load-retry')!.click(); await flush()
  expect(prepare).toHaveBeenCalledTimes(2)
  expect(dialog.querySelector('[role="alert"]')).toBeNull()
})

it('replaces content inside the same open dialog without reopening or unlocking the page', async () => {
  const props = reactive({ title: 'First', contentKey: 'q1', images: [{ src: '/first', width: 600, height: 900 }] })
  host = document.createElement('div'); document.body.append(host)
  app = createApp({ render: () => h(FullscreenReader, props) }); app.mount(host); await flush()
  const dialog = document.querySelector<HTMLDialogElement>('.fullscreen-reader')!
  const show = vi.fn(function (this: HTMLDialogElement) { this.open = true })
  const close = vi.fn(function (this: HTMLDialogElement) { this.open = false })
  dialog.showModal = show; dialog.close = close
  host.querySelector('button')!.click(); await flush()
  props.title = 'Second'; props.contentKey = 'q2'; props.images = [{ src: '/second', width: 600, height: 900 }]; await flush()
  expect(document.querySelector('.fullscreen-reader')).toBe(dialog)
  expect(dialog.open).toBe(true)
  expect(dialog.getAttribute('aria-label')).toBe('Second')
  expect(dialog.querySelector('img')!.getAttribute('src')).toBe('/second')
  expect(show).toHaveBeenCalledTimes(1)
  expect(close).not.toHaveBeenCalled()
  expect(document.body.style.overflow).toBe('hidden')
})
it('exposes recovery actions inside the open modal without changing ordinary toolbar controls',async()=>{
  host=document.createElement('div');document.body.append(host)
  const reconnect=vi.fn(),skip=vi.fn()
  const issue=reactive({visible:false})
  app=createApp({render:()=>h(FullscreenReader,{title:'Question',images:[{src:'/first',width:600,height:900}]},{recovery:()=>issue.visible?h('div',{class:'test-recovery'},[
    h('button',{onClick:reconnect},'Reconnect timer'),h('button',{onClick:skip},'Save without duration'),
  ]):null})})
  app.mount(host);await flush()
  const dialog=document.querySelector<HTMLDialogElement>('.fullscreen-reader')!
  dialog.showModal=function(){this.open=true}
  dialog.close=function(){this.open=false;this.dispatchEvent(new Event('close'))}
  host.querySelector('button')!.click();await flush()
  expect(dialog.querySelector('.test-recovery')).toBeNull()
  const ordinaryButtons=dialog.querySelectorAll('.reader-toolbar button').length
  issue.visible=true;await flush()
  const buttons=dialog.querySelectorAll<HTMLButtonElement>('.test-recovery button')
  expect(buttons).toHaveLength(2);buttons[0]!.click();buttons[1]!.click()
  expect(reconnect).toHaveBeenCalledOnce();expect(skip).toHaveBeenCalledOnce()
  expect(dialog.open).toBe(true)
  expect(dialog.querySelectorAll('.reader-toolbar button')).toHaveLength(ordinaryButtons)
})

it('keeps modal overlays inside the native dialog and returns focus to the original trigger', async () => {
  const { dialog } = await mount()
  const trigger = host.querySelector<HTMLButtonElement>('button')!
  trigger.focus(); trigger.click(); await flush()
  expect(dialog.querySelector('[data-overlay-host]')).not.toBeNull()
  expect(dialog.querySelector('[aria-label="Fit to width"]')).not.toBeNull()
  dialog.querySelector<HTMLButtonElement>('.reader-close')!.click(); await flush()
  expect(document.activeElement).toBe(trigger)
})

it('ignores a queued native close event after a rapid reopen', async()=>{
 const {dialog}=await mount()
 const trigger=host.querySelector<HTMLButtonElement>('button')!
 trigger.click();await flush()
 dialog.close=function(){this.open=false}
 dialog.querySelector<HTMLButtonElement>('.reader-close')!.click();await flush()
 trigger.click();await flush()
 dialog.dispatchEvent(new Event('close'));await flush()
 expect(dialog.open).toBe(true)
 expect(document.body.style.overflow).toBe('hidden')
 expect(dialog.querySelectorAll('img')).toHaveLength(2)
 dialog.querySelector<HTMLButtonElement>('.reader-close')!.click();await flush()
 expect(document.body.style.overflow).toBe('')
})

it('expires repeated success and shortcut feedback without changing the reader layout', async () => {
 const {dialog,vm}=await mount()
 host.querySelector('button')!.click();await flush();vi.useFakeTimers()
 try {
  vm.showFeedback('Added to favorites');await flush()
  expect(dialog.querySelector('.reader-toast')?.textContent).toBe('Added to favorites')
  await vi.advanceTimersByTimeAsync(800);vm.showFeedback('Added to favorites')
  await vi.advanceTimersByTimeAsync(700);await flush()
  expect(dialog.querySelector('.reader-toast')?.textContent).toBe('Added to favorites')
  await vi.advanceTimersByTimeAsync(800);await flush()
  expect(dialog.querySelector('.reader-toast')).toBeNull()
  vm.flashShortcut('favorite');await flush()
  expect(dialog.querySelector('.reader-toast')?.textContent).toBe('F')
  await vi.advanceTimersByTimeAsync(750);await flush()
  expect(dialog.querySelector('.reader-toast')).toBeNull()
  vm.showFeedback('Saved');await flush()
  dialog.querySelector<HTMLButtonElement>('.reader-close')!.click();await flush()
  expect(dialog.querySelector('.reader-toast')).toBeNull()
 } finally {vi.useRealTimers()}
})

it('keeps the supplied timer visible and reactive inside the open fullscreen toolbar',async()=>{
  const state=reactive({time:'1:23',key:'question-a'})
  host=document.createElement('div');document.body.append(host)
  app=createApp({render:()=>h(FullscreenReader,{title:'Question',contentKey:state.key,images:[]},{timer:()=>state.time})});app.mount(host);await flush()
  const dialog=document.querySelector<HTMLDialogElement>('.fullscreen-reader')!
  dialog.showModal=function(){this.open=true}
  dialog.close=function(){this.open=false}
  host.querySelector('button')!.click();await flush()
  const timer=dialog.querySelector('[role="timer"]')!
  expect(timer.textContent).toBe('1:23')
  state.time='1:24';await flush();expect(timer.textContent).toBe('1:24')
  state.key='question-b';state.time='0:00';await flush()
  expect(dialog.open).toBe(true);expect(dialog.querySelector('[role="timer"]')).toBe(timer);expect(timer.textContent).toBe('0:00')
})

function makeTouchEvent(type: string, touches: Array<{ clientX: number; clientY: number }>, changedTouches = touches) {
  const event = new Event(type, { bubbles: true, cancelable: true }) as unknown as TouchEvent
  Object.defineProperty(event, 'touches', { value: touches })
  Object.defineProperty(event, 'changedTouches', { value: changedTouches })
  return event
}

it('supports touch pinch zoom up to 350%, double-tap 100%<->200%, and floating reset pill', async () => {
  const { dialog } = await mount()
  host.querySelector('button')!.click(); await flush()
  const scroll = dialog.querySelector<HTMLElement>('.reader-scroll')!
  expect(dialog.querySelector('.reader-reset-zoom')).toBeNull()

  // Two-finger pinch zoom: 100px -> 300px => 300%
  scroll.dispatchEvent(makeTouchEvent('touchstart', [{ clientX: 100, clientY: 100 }, { clientX: 200, clientY: 100 }]))
  scroll.dispatchEvent(makeTouchEvent('touchmove', [{ clientX: 50, clientY: 100 }, { clientX: 350, clientY: 100 }]))
  scroll.dispatchEvent(makeTouchEvent('touchend', [], [{ clientX: 350, clientY: 100 }]))
  await flush()
  expect(dialog.querySelector<HTMLElement>('.reader-document')!.style.width).toBe('300%')
  const resetPill = dialog.querySelector<HTMLButtonElement>('.reader-reset-zoom')!
  expect(resetPill).not.toBeNull()
  expect(resetPill.textContent).toContain('300%')

  // Click floating reset pill -> back to 100%
  resetPill.click(); await flush()
  expect(dialog.querySelector<HTMLElement>('.reader-document')!.style.width).toBe('100%')
  expect(dialog.querySelector('.reader-reset-zoom')).toBeNull()

  // Touch double-tap toggles 100% -> 200% -> 100%
  const img = dialog.querySelector('img')!
  img.dispatchEvent(makeTouchEvent('touchstart', [{ clientX: 120, clientY: 140 }]))
  img.dispatchEvent(makeTouchEvent('touchend', [], [{ clientX: 120, clientY: 140 }]))
  img.dispatchEvent(makeTouchEvent('touchstart', [{ clientX: 122, clientY: 142 }]))
  img.dispatchEvent(makeTouchEvent('touchend', [], [{ clientX: 122, clientY: 142 }]))
  await flush()
  expect(dialog.querySelector<HTMLElement>('.reader-document')!.style.width).toBe('200%')

  img.dispatchEvent(makeTouchEvent('touchstart', [{ clientX: 120, clientY: 140 }]))
  img.dispatchEvent(makeTouchEvent('touchend', [], [{ clientX: 120, clientY: 140 }]))
  img.dispatchEvent(makeTouchEvent('touchstart', [{ clientX: 120, clientY: 140 }]))
  img.dispatchEvent(makeTouchEvent('touchend', [], [{ clientX: 120, clientY: 140 }]))
  await flush()
  expect(dialog.querySelector<HTMLElement>('.reader-document')!.style.width).toBe('100%')
})

it('cycles scan eye-care filter and persists in dedicated localStorage key', async () => {
  const { dialog } = await mount()
  host.querySelector('button')!.click(); await flush()
  const filterBtn = dialog.querySelector<HTMLButtonElement>('.reader-filter-toggle')!
  const doc = dialog.querySelector<HTMLElement>('.reader-document')!
  expect(filterBtn.getAttribute('data-scan-filter')).toBe('off')
  expect(doc.classList.contains('scan-filter-soft')).toBe(false)

  filterBtn.click(); await flush()
  expect(filterBtn.getAttribute('data-scan-filter')).toBe('soft')
  expect(doc.classList.contains('scan-filter-soft')).toBe(true)

  filterBtn.click(); await flush()
  expect(filterBtn.getAttribute('data-scan-filter')).toBe('dark-invert')
  expect(doc.classList.contains('scan-filter-dark-invert')).toBe(true)
  expect(JSON.parse(localStorage.getItem(READER_UI_STORAGE_KEY) || '{}').scanFilter).toBe('dark-invert')

  filterBtn.click(); await flush()
  expect(filterBtn.getAttribute('data-scan-filter')).toBe('off')
})

it('enables wide-screen question/answer split mode via button and S shortcut when allowed', async () => {
  Object.defineProperty(window, 'innerWidth', { value: 1180, configurable: true })
  const onSplitChange = vi.fn()
  host = document.createElement('div'); document.body.append(host)
  app = createApp(FullscreenReader, {
    title: 'Question 1',
    images: [{ src: '/q1.png', width: 600, height: 800 }],
    canSplit: true,
    secondaryTitle: 'Answer 1',
    secondaryImages: [{ src: '/a1.png', width: 600, height: 800 }],
    secondaryMarkdown: 'Solution text',
    onSplitChange,
  })
  app.mount(host); await flush()
  const dialog = document.querySelector<HTMLDialogElement>('.fullscreen-reader')!
  dialog.showModal = function () { this.open = true }
  dialog.close = function () { this.open = false; this.dispatchEvent(new Event('close')) }
  host.querySelector('button')!.click(); await flush()

  const splitBtn = dialog.querySelector<HTMLButtonElement>('.reader-split-toggle')!
  expect(splitBtn).not.toBeNull()
  expect(dialog.querySelector('.reader-scroll.is-split')).toBeNull()

  // Toggle on via S keyboard shortcut
  dialog.dispatchEvent(new KeyboardEvent('keydown', { key: 's', bubbles: true, cancelable: true }))
  await flush()
  expect(dialog.querySelector('.reader-scroll.is-split')).not.toBeNull()
  expect(dialog.querySelector('.reader-split-primary img')?.getAttribute('src')).toBe('/q1.png')
  expect(dialog.querySelector('.reader-split-secondary img')?.getAttribute('src')).toBe('/a1.png')
  expect(onSplitChange).toHaveBeenCalledWith(true)
  expect(JSON.parse(localStorage.getItem(READER_UI_STORAGE_KEY) || '{}').splitMode).toBe(true)

  // Narrow viewport hides split even if preference is true
  Object.defineProperty(window, 'innerWidth', { value: 700, configurable: true })
  window.dispatchEvent(new Event('resize')); await flush()
  expect(dialog.querySelector('.reader-split-toggle')).toBeNull()
  expect(dialog.querySelector('.reader-scroll.is-split')).toBeNull()
})
