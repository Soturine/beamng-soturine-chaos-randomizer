<template>
  <section class="scr-panel" aria-labelledby="scr-chaos-title">
    <h2 id="scr-chaos-title" class="scr-sr-only">{{ t('nav.chaos') }}</h2>
    <ChaosActions />
    <ChaosIntensity />
    <StatusBanner v-if="settings.seedMode === 'fixed'" tone="warning">{{ t('status.fixedSeed') }}</StatusBanner>
    <LockControls />
    <button v-if="core.canUndo" type="button" :disabled="core.busy" @click="stores.command.send('runAction', ['undo'])">{{ t('chaos.undoLast') }}</button>
    <ChaosAdvanced />
  </section>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import ChaosActions from "./ChaosActions.vue"
import ChaosIntensity from "./ChaosIntensity.vue"
import ChaosAdvanced from "./ChaosAdvanced.vue"
import LockControls from "./LockControls.vue"
import StatusBanner from "../common/StatusBanner.vue"
const stores = useStores()
const core = stores.core.state
const settings = stores.settings.state
const { t } = stores.i18n
</script>
