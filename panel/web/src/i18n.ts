// The panel's two languages. Pages are written in Chinese; t() returns that
// text as it is, or its English from locales/en.ts. Placeholders are {name};
// an English entry "one|other" picks by {n}. The language is the browser's
// (Chinese for zh-*, English otherwise) until it is picked, then kept here.
import { ref } from 'vue'
import { EN } from './locales/en'

export type Lang = 'zh' | 'en'
const KEY = 'roomkey-lang'

function initial(): Lang {
  try {
    const saved = localStorage.getItem(KEY)
    if (saved === 'zh' || saved === 'en') return saved
  } catch { /* no storage: the browser's language */ }
  return /^zh\b/i.test(typeof navigator === 'undefined' ? '' : navigator.language || '') ? 'zh' : 'en'
}
const mark = (l: Lang) => { if (typeof document !== 'undefined') document.documentElement.lang = l === 'zh' ? 'zh-CN' : 'en' }

export const lang = ref<Lang>(initial())
mark(lang.value)

export function setLang(l: Lang) {
  lang.value = l
  mark(l)
  try { localStorage.setItem(KEY, l) } catch { /* kept for this visit only */ }
}

type Vars = Record<string, string | number>

/** The text in the page's language. */
export function t(zh: string, vars?: Vars): string {
  let s = lang.value === 'en' ? (EN[zh] ?? zh) : zh
  if (vars && s.includes('|') && typeof vars.n === 'number') {
    const [one, other] = s.split('|')
    s = vars.n === 1 ? one : other
  }
  return vars ? s.replace(/\{(\w+)\}/g, (m, k: string) => (k in vars ? String(vars[k]) : m)) : s
}

/** A list joined the way the language writes one: "a、b、c" / "a, b, c". */
export const joinList = (xs: string[]) => xs.join(lang.value === 'zh' ? '、' : ', ')

export const locale = () => (lang.value === 'zh' ? 'zh-CN' : 'en-GB')
