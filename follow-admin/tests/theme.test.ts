import assert from 'node:assert/strict'
import test from 'node:test'
import {
  THEME_STORAGE_KEY,
  applyThemeToDocument,
  initTheme,
  parseStoredTheme,
  persistTheme,
  resolveInitialTheme,
  setTheme,
  toggleTheme,
  useTheme
} from '../src/utils/theme.ts'

function createMemoryStorage(initial: Record<string, string> = {}) {
  const store = new Map<string, string>(Object.entries(initial))
  return {
    getItem(key: string): string | null {
      return store.has(key) ? store.get(key)! : null
    },
    setItem(key: string, value: string): void {
      store.set(key, value)
    },
    dump(): Record<string, string> {
      return Object.fromEntries(store.entries())
    }
  }
}

function createFakeRoot() {
  const classes = new Set<string>()
  return {
    dataset: {} as Record<string, string | undefined>,
    classList: {
      toggle(token: string, force?: boolean): boolean {
        if (force === undefined) {
          if (classes.has(token)) {
            classes.delete(token)
            return false
          }
          classes.add(token)
          return true
        }
        if (force) {
          classes.add(token)
          return true
        }
        classes.delete(token)
        return false
      }
    },
    style: {
      colorScheme: ''
    },
    hasClass(token: string): boolean {
      return classes.has(token)
    }
  }
}

test('parseStoredTheme accepts only explicit dark and light values', () => {
  assert.equal(parseStoredTheme('dark'), 'dark')
  assert.equal(parseStoredTheme('light'), 'light')
  assert.equal(parseStoredTheme('system'), null)
  assert.equal(parseStoredTheme(''), null)
  assert.equal(parseStoredTheme(null), null)
  assert.equal(parseStoredTheme(undefined), null)
})

test('resolveInitialTheme prioritizes persisted preference over system preference', () => {
  const storage = createMemoryStorage({ [THEME_STORAGE_KEY]: 'light' })
  const darkMedia = (query: string) => ({ matches: query.includes('dark') })

  assert.equal(resolveInitialTheme(storage, darkMedia), 'light')

  const invalidStorage = createMemoryStorage({ [THEME_STORAGE_KEY]: 'auto' })
  const lightMedia = (query: string) => ({ matches: query.includes('light') })
  assert.equal(resolveInitialTheme(invalidStorage, lightMedia), 'light')

  assert.equal(resolveInitialTheme(null, darkMedia), 'dark')
  assert.equal(resolveInitialTheme(null, null), 'dark')
})

test('resolveInitialTheme and persistTheme tolerate restricted browser storage', () => {
  const throwingStorage = {
    getItem(): string | null {
      throw new Error('SecurityError')
    },
    setItem(): void {
      throw new Error('QuotaExceededError')
    }
  }

  const lightMedia = (query: string) => ({ matches: query.includes('light') })
  assert.equal(resolveInitialTheme(throwingStorage, lightMedia), 'light')
  assert.doesNotThrow(() => persistTheme('light', throwingStorage))
})

test('applyThemeToDocument synchronizes dataset, dark class, and color-scheme', () => {
  const root = createFakeRoot()

  applyThemeToDocument('dark', root)
  assert.equal(root.dataset.theme, 'dark')
  assert.equal(root.hasClass('dark'), true)
  assert.equal(root.style.colorScheme, 'dark')

  applyThemeToDocument('light', root)
  assert.equal(root.dataset.theme, 'light')
  assert.equal(root.hasClass('dark'), false)
  assert.equal(root.style.colorScheme, 'light')
})

test('initTheme, setTheme, and toggleTheme update reactive state, DOM root, and storage', () => {
  const storage = createMemoryStorage()
  const root = createFakeRoot()
  const { theme, isDark } = useTheme()

  const initial = initTheme(storage, null, root)
  assert.equal(initial, 'dark')
  assert.equal(theme.value, 'dark')
  assert.equal(isDark.value, true)
  assert.equal(root.dataset.theme, 'dark')

  const toggled = toggleTheme(storage, root)
  assert.equal(toggled, 'light')
  assert.equal(theme.value, 'light')
  assert.equal(isDark.value, false)
  assert.equal(root.dataset.theme, 'light')
  assert.equal(root.hasClass('dark'), false)
  assert.equal(storage.getItem(THEME_STORAGE_KEY), 'light')

  setTheme('dark', storage, root)
  assert.equal(theme.value, 'dark')
  assert.equal(isDark.value, true)
  assert.equal(root.dataset.theme, 'dark')
  assert.equal(root.hasClass('dark'), true)
  assert.equal(storage.getItem(THEME_STORAGE_KEY), 'dark')
})
