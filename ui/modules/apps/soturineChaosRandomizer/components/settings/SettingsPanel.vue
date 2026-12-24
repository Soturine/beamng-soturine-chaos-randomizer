<template>
  <section class="scr-panel" aria-labelledby="scr-settings-title">
    <h2 id="scr-settings-title" class="scr-panel-title">{{ t('nav.settings') }}</h2>
    <LanguageSettings />
    <ContentSettings />
    <SafetySettings />
    <SeedSettings />
    <PersistenceSettings />
    <PerformanceSettings />
    <CompatibilitySettings />
  </section>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import LanguageSettings from "./LanguageSettings.vue"
import ContentSettings from "./ContentSettings.vue"
import SafetySettings from "./SafetySettings.vue"
import SeedSettings from "./SeedSettings.vue"
import PersistenceSettings from "./PersistenceSettings.vue"
import PerformanceSettings from "./PerformanceSettings.vue"
import CompatibilitySettings from "./CompatibilitySettings.vue"
const { i18n: { t } } = useStores()
</script>
