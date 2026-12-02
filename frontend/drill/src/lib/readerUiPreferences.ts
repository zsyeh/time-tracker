import { ref } from 'vue'
import { typeText } from './examTypes'

export const READER_UI_STORAGE_KEY = 'learning.reader-ui.v1'

export type ScanFilterMode = 'off' | 'soft' | 'dark-invert'
export type QuestionCanvasFitMode = 'fit' | 'width'

interface ReaderUiState {
  scanFilter: ScanFilterMode
  splitMode: boolean
  canvasFit: QuestionCanvasFitMode
}

const VALID_SCAN_FILTERS: ReadonlyArray<ScanFilterMode> = ['off', 'soft', 'dark-invert']
const VALID_CANVAS_FITS: ReadonlyArray<QuestionCanvasFitMode> = ['fit', 'width']

function defaultState(): ReaderUiState {
  return {
    scanFilter: 'off',
    splitMode: false,
    canvasFit: 'fit',
  }
}

function readStoredState(): ReaderUiState {
  const fallback = defaultState()
  if (typeof window === 'undefined') return fallback
  try {
    const raw = window.localStorage.getItem(READER_UI_STORAGE_KEY)
    if (!raw) return fallback
    const parsed = JSON.parse(raw) as Partial<ReaderUiState> | null
    if (!parsed || typeof parsed !== 'object') return fallback
    return {
      scanFilter: VALID_SCAN_FILTERS.includes(parsed.scanFilter as ScanFilterMode) ? (parsed.scanFilter as ScanFilterMode) : 'off',
      splitMode: parsed.splitMode === true,
      canvasFit: VALID_CANVAS_FITS.includes(parsed.canvasFit as QuestionCanvasFitMode) ? (parsed.canvasFit as QuestionCanvasFitMode) : 'fit',
    }
  } catch {
    return fallback
  }
}

const initial = readStoredState()
export const scanFilter = ref<ScanFilterMode>(initial.scanFilter)
export const splitMode = ref<boolean>(initial.splitMode)
export const canvasFit = ref<QuestionCanvasFitMode>(initial.canvasFit)

function persistState() {
  if (typeof window === 'undefined') return
  try {
    const payload: ReaderUiState = {
      scanFilter: scanFilter.value,
      splitMode: splitMode.value,
      canvasFit: canvasFit.value,
    }
    window.localStorage.setItem(READER_UI_STORAGE_KEY, JSON.stringify(payload))
  } catch {
    // Ignore storage quota / private-browsing failures.
  }
}

export function setScanFilter(mode: ScanFilterMode) {
  if (!VALID_SCAN_FILTERS.includes(mode)) return
  scanFilter.value = mode
  persistState()
}

export function cycleScanFilter(): ScanFilterMode {
  const index = VALID_SCAN_FILTERS.indexOf(scanFilter.value)
  const next = VALID_SCAN_FILTERS[(index + 1) % VALID_SCAN_FILTERS.length]!
  setScanFilter(next)
  return next
}

export function setSplitMode(enabled: boolean) {
  splitMode.value = Boolean(enabled)
  persistState()
}

export function setCanvasFit(mode: QuestionCanvasFitMode) {
  if (!VALID_CANVAS_FITS.includes(mode)) return
  canvasFit.value = mode
  persistState()
}

export function toggleCanvasFit(): QuestionCanvasFitMode {
  const next: QuestionCanvasFitMode = canvasFit.value === 'fit' ? 'width' : 'fit'
  setCanvasFit(next)
  return next
}

export function reloadReaderUiPreferences() {
  const loaded = readStoredState()
  scanFilter.value = loaded.scanFilter
  splitMode.value = loaded.splitMode
  canvasFit.value = loaded.canvasFit
}

export function scanFilterClass(mode: ScanFilterMode = scanFilter.value): string {
  if (mode === 'soft') return 'scan-filter-soft'
  if (mode === 'dark-invert') return 'scan-filter-dark-invert'
  return ''
}

export function scanFilterLabel(mode: ScanFilterMode = scanFilter.value): string {
  if (mode === 'soft') return typeText('柔和纸面', 'Soft paper')
  if (mode === 'dark-invert') return typeText('深色反色', 'Dark invert')
  return typeText('原图', 'Original')
}
