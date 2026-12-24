import { computed } from "vue"
import { LOCALES } from "../services/i18n.js"

// The language list always shows each language in its own name.
export function useLocaleChoice(stores) {
  const { t, localeMode, manualLocale } = stores.i18n
  const selected = computed(() => localeMode.value === "manual" ? manualLocale.value : "auto")
  const items = computed(() => [{ value: "auto", label: t("settings.localeAuto") }, ...LOCALES])
  function choose(value) {
    const patch = value === "auto" ? { localeMode: "auto" } : { localeMode: "manual", manualLocale: value }
    const settings = stores.settings.state
    settings.uiPreferences = Object.assign(settings.uiPreferences || {}, patch)
    stores.i18n.setPreference({ localeMode: patch.localeMode, manualLocale: patch.manualLocale || manualLocale.value })
    stores.command.send("updateUIPreferences", [patch])
  }
  return { selected, items, choose }
}
