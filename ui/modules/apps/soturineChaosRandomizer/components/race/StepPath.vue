<template>
  <div class="scr-steps" role="tablist" :aria-label="t('nav.race')">
    <button v-for="step in steps" :key="step.value" type="button" role="tab" bng-nav-item
      :aria-selected="layout.raceStep === step.value" :aria-label="step.label"
      :class="{ 'is-active': layout.raceStep === step.value, 'is-done': step.done }" @click="go(step.value)">
      <i aria-hidden="true">{{ step.number }}</i><span>{{ step.label }}</span>
    </button>
  </div>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import { useRaceSteps } from "../../composables/useRaceSteps.js"
const stores = useStores()
const layout = stores.uiLayout.state
const { t } = stores.i18n
const { steps, go } = useRaceSteps(stores)
</script>
