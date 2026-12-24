import { computed, ref } from "vue"
import enUS from "../i18n/en-US.json"
import ptBR from "../i18n/pt-BR.json"
import esES from "../i18n/es-ES.json"
import deDE from "../i18n/de-DE.json"
import frFR from "../i18n/fr-FR.json"
import plPL from "../i18n/pl-PL.json"
import ruRU from "../i18n/ru-RU.json"
import ukUA from "../i18n/uk-UA.json"
import csCZ from "../i18n/cs-CZ.json"
import svSE from "../i18n/sv-SE.json"
import trTR from "../i18n/tr-TR.json"
import zhHans from "../i18n/zh-Hans.json"
import { auditCatalog, terminologyForLocale } from "../i18n/terminology.js"

const messages = {
  "en-US": enUS,
  "pt-BR": ptBR,
  "es-ES": esES,
  "de-DE": deDE,
  "fr-FR": frFR,
  "pl-PL": plPL,
  "ru-RU": ruRU,
  "uk-UA": ukUA,
  "cs-CZ": csCZ,
  "sv-SE": svSE,
  "tr-TR": trTR,
  "zh-Hans": zhHans,
}

// Each language in its own name, in the order the player sees them.
export const LOCALES = Object.freeze([
  { value: "en-US", label: "English" },
  { value: "pt-BR", label: "Português (Brasil)" },
  { value: "es-ES", label: "Español" },
  { value: "de-DE", label: "Deutsch" },
  { value: "fr-FR", label: "Français" },
  { value: "pl-PL", label: "Polski" },
  { value: "ru-RU", label: "Русский" },
  { value: "uk-UA", label: "Українська" },
  { value: "cs-CZ", label: "Čeština" },
  { value: "sv-SE", label: "Svenska" },
  { value: "tr-TR", label: "Türkçe" },
  { value: "zh-Hans", label: "中文（简体）" },
])
const FAMILIES = Object.freeze(Object.fromEntries(LOCALES.map(({ value }) => [value.slice(0, 2), value])))
const humanizeKey = key => {
  const leaf = String(key || "").split(".").pop() || ""
  const words = leaf.replace(/([a-z0-9])([A-Z])/g, "$1 $2").replaceAll("_", " ").replaceAll("-", " ").trim()
  return words ? words.charAt(0).toLocaleUpperCase() + words.slice(1) : "Unknown"
}
// Any regional variant of a supported language uses its catalog; others read English.
export const normalizeLocale = value =>
  FAMILIES[String(value || "").trim().toLowerCase().split(/[-_]/)[0]] || "en-US"

export function createI18n() {
  const gameLocale = ref("en-US")
  const localeMode = ref("auto")
  const manualLocale = ref("en-US")
  const locale = computed(() => localeMode.value === "auto" ? normalizeLocale(gameLocale.value) : normalizeLocale(manualLocale.value))

  function interpolate(template, values) {
    return String(template).replace(/\{([A-Za-z0-9_]+)\}/g, (_, key) =>
      Object.prototype.hasOwnProperty.call(values || {}, key) ? String(values[key]) : `{${key}}`
    )
  }

  function t(key, values = {}) {
    const translated = messages[locale.value]?.[key] ?? messages["en-US"][key] ?? humanizeKey(key)
    return interpolate(translated, values)
  }

  const has = key => messages[locale.value]?.[key] !== undefined || messages["en-US"][key] !== undefined

  // Text for a backend result code. An unlisted code never reaches the player,
  // but a failure must still read as a failure.
  function resultLabel(code, success, values) {
    const key = `result.${code || "unknown"}`
    if (has(key)) return t(key, values)
    return t(success === false ? "result.unknownFailure" : "result.unknown", values)
  }

  function plural(key, count, values = {}) {
    const suffix = Number(count) === 1 ? ".one" : ".other"
    return t(`${key}${suffix}`, { ...values, count: formatNumber(count) })
  }

  function formatNumber(value, options = {}) {
    return new Intl.NumberFormat(locale.value, options).format(Number(value) || 0)
  }

  function setPreference(value) {
    if (typeof value === "string") {
      localeMode.value = value === "auto" ? "auto" : "manual"
      if (value !== "auto") manualLocale.value = normalizeLocale(value)
      return
    }
    localeMode.value = value?.localeMode === "manual" ? "manual" : "auto"
    manualLocale.value = normalizeLocale(value?.manualLocale || manualLocale.value)
  }

  return {
    locale, localeMode, manualLocale, t, plural, formatNumber,
    terminology: computed(() => terminologyForLocale(locale.value)),
    catalogIssues: computed(() => auditCatalog(locale.value, messages[locale.value])),
    has, resultLabel,
    setGameLocale: value => { gameLocale.value = normalizeLocale(value) },
    setPreference,
  }
}
