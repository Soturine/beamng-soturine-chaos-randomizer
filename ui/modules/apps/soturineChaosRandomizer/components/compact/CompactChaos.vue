<template>
  <ChaosActions compact />
  <ChaosIntensity />
  <button v-if="core.canUndo" type="button" :disabled="core.busy" @click="stores.command.send('runAction', ['undo'])">{{ t('chaos.undoLast') }}</button>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import ChaosActions from "../chaos/ChaosActions.vue"
import ChaosIntensity from "../chaos/ChaosIntensity.vue"
const stores = useStores()
const core = stores.core.state
const { t } = stores.i18n
</script>
