<template>
  <SettingsSection :title="t('settings.seed')" :summary="t(`settings.seedMode.${settings.seedMode || 'random'}`)">
    <ScrSelect :model-value="settings.seedMode" :label="t('settings.seedModeLabel')" :items="seedItems" @update:model-value="value => update('seedMode', value)" />
    <label v-if="settings.seedMode === 'fixed'" class="scr-field">
      <span>{{ t('settings.manualSeed') }}</span>
      <input :value="settings.manualSeed" maxlength="128" @change="update('manualSeed', $event.target.value)" />
    </label>
  </SettingsSection>
</template>

<script setup>
import { computed } from "vue"
import { useStores } from "../../stores/index.js"
import ScrSelect from "../common/ScrSelect.vue"
import SettingsSection from "./SettingsSection.vue"

const stores = useStores()
const settings = stores.settings.state
const { t } = stores.i18n
const seedItems = computed(() => [
  { value: "random", label: t("settings.randomSeed") },
  { value: "fixed", label: t("settings.fixedSeed") },
])
const update = (field, value) => stores.command.send("updateSettings", [{ [field]: value }])
</script>
