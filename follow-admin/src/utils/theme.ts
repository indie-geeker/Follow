import { computed, readonly, ref } from 'vue'

export type AdminTheme = 'dark' | 'light'

export const THEME_STORAGE_KEY = 'follow-admin-theme'

interface StorageReader {
  getItem(key: string): string | null
}

interface StorageWriter {
  setItem(key: string, value: string): void
}

interface MediaQueryMatcher {
  (query: string): { matches: boolean }
}

interface ThemeRootElement {
  dataset: DOMStringMap | Record<string, string | undefined>
  classList: {
    toggle(token: string, force?: boolean): boolean
  }
  style?: {
    colorScheme?: string
  }
}

const currentTheme = ref<AdminTheme>('dark')

export function parseStoredTheme(value: string | null | undefined): AdminTheme | null {
  if (value === 'dark' || value === 'light') return value
  return null
}

export function resolveInitialTheme(
  storage?: StorageReader | null,
  matchMediaFn?: MediaQueryMatcher | null
): AdminTheme {
  if (storage) {
    try {
      const stored = parseStoredTheme(storage.getItem(THEME_STORAGE_KEY))
      if (stored) return stored
    } catch {
      // Fall through to system preference when browser storage is inaccessible.
    }
  }

  if (matchMediaFn) {
    try {
      if (matchMediaFn('(prefers-color-scheme: light)').matches) {
        return 'light'
      }
      if (matchMediaFn('(prefers-color-scheme: dark)').matches) {
        return 'dark'
      }
    } catch {
      // Fall back to dark when matchMedia is unavailable.
    }
  }

  return 'dark'
}

export function applyThemeToDocument(
  theme: AdminTheme,
  root?: ThemeRootElement | null
): void {
  if (!root) return
  root.dataset.theme = theme
  root.classList.toggle('dark', theme === 'dark')
  if (root.style) {
    root.style.colorScheme = theme
  }
}

export function persistTheme(
  theme: AdminTheme,
  storage?: StorageWriter | null
): void {
  if (!storage) return
  try {
    storage.setItem(THEME_STORAGE_KEY, theme)
  } catch {
    // Ignore storage write errors in restricted browsing contexts.
  }
}

function getDefaultStorage(): Storage | null {
  try {
    return typeof localStorage !== 'undefined' ? localStorage : null
  } catch {
    return null
  }
}

function getDefaultMatchMedia(): MediaQueryMatcher | null {
  return typeof window !== 'undefined' && typeof window.matchMedia === 'function'
    ? (query: string) => window.matchMedia(query)
    : null
}

function getDefaultRoot(): HTMLElement | null {
  return typeof document !== 'undefined' ? document.documentElement : null
}

export function initTheme(
  storage: StorageReader | null = getDefaultStorage(),
  matchMediaFn: MediaQueryMatcher | null = getDefaultMatchMedia(),
  root: ThemeRootElement | null = getDefaultRoot()
): AdminTheme {
  const theme = resolveInitialTheme(storage, matchMediaFn)
  currentTheme.value = theme
  applyThemeToDocument(theme, root)
  return theme
}

export function setTheme(
  theme: AdminTheme,
  storage: StorageWriter | null = getDefaultStorage(),
  root: ThemeRootElement | null = getDefaultRoot()
): void {
  currentTheme.value = theme
  applyThemeToDocument(theme, root)
  persistTheme(theme, storage)
}

export function toggleTheme(
  storage: StorageWriter | null = getDefaultStorage(),
  root: ThemeRootElement | null = getDefaultRoot()
): AdminTheme {
  const next: AdminTheme = currentTheme.value === 'dark' ? 'light' : 'dark'
  setTheme(next, storage, root)
  return next
}

export function useTheme() {
  return {
    theme: readonly(currentTheme),
    isDark: computed(() => currentTheme.value === 'dark'),
    setTheme,
    toggleTheme
  }
}
