<template>
  <header class="scr-header">
    <img src="../../assets/branding/fox-64.png" alt="" aria-hidden="true" />
    <div class="scr-brand">
      <strong>{{ t('app.brandShort') }}</strong>
      <span><em>{{ t('app.subtitle') }}</em> <b class="scr-version">v{{ core.extensionVersion || '0.8.1' }}</b></span>
    </div>
    <button type="button" class="is-icon" :aria-label="layout.compact ? t('app.expand') : t('app.compact')" :title="layout.compact ? t('app.expand') : t('app.compact')" @click="$emit('toggle-compact')"><i class="scr-chevron" :class="{ 'is-up': !layout.compact }" aria-hidden="true"></i></button>
    <button type="button" class="is-icon" :class="{ 'is-active': layout.activeTab === 'settings' }" :aria-label="t('app.settings')" :title="t('app.settings')" @click="$emit('settings')">⚙</button>
  </header>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
defineEmits(["toggle-compact", "settings"])
const stores = useStores()
const core = stores.core.state
const layout = stores.uiLayout.state
const { t } = stores.i18n
</script>
