<template>
  <details class="scr-card scr-progressive">
    <summary>{{ t('chaos.advanced') }}</summary>
    <div class="scr-actions">
      <button type="button" :disabled="core.busy" @click="stores.command.send('rerollUnlocked', [{}])">{{ t('chaos.rerollUnlocked') }}</button>
      <button type="button" :disabled="core.busy" @click="stores.command.send('spawnSafeVehicle')">{{ t('chaos.safeVehicle') }}</button>
      <button type="button" :disabled="core.busy" @click="stores.command.send('runAction', ['reindex'])">{{ t('chaos.reindex') }}</button>
      <button type="button" :disabled="core.busy" @click="stores.command.send('retryQuarantinedConfigurations')">{{ t('chaos.retryQuarantine') }}</button>
    </div>
  </details>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
const stores = useStores()
const core = stores.core.state
const { t } = stores.i18n
</script>
