<template>
  <SettingsSection :title="t('settings.safety')">
    <ToggleField v-for="[field, label] in fields" :key="field" :model-value="settings[field] === true" :label="t(label)" @update:model-value="value => update(field, value)" />
  </SettingsSection>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import ToggleField from "../common/ToggleField.vue"
import SettingsSection from "./SettingsSection.vue"
const stores = useStores()
const settings = stores.settings.state
const { t } = stores.i18n
const fields = [
  ["protectCriticalParts", "settings.protectCritical"], ["allowMissingParts", "settings.allowMissing"],
  ["extremeTuning", "settings.extremeTuning"], ["allowPartialResult", "settings.partialResult"],
]
const update = (field, value) => stores.command.send("updateSettings", [{ [field]: value }])
</script>
