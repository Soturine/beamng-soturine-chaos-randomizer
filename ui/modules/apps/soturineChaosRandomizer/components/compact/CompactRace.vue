<template>
  <StepPath />
  <ErrorBoundary :key="layout.raceStep" :scope="`race-compact:${layout.raceStep}`" :area-key="`race.${layout.raceStep}`" back-key="errors.backToCars" @back="go('setup')">
    <CompactRaceCars v-if="layout.raceStep === 'setup'" />
    <CompactRaceFormation v-else-if="layout.raceStep === 'formation'" />
    <CompactRaceBehavior v-else-if="layout.raceStep === 'behavior'" />
    <CompactRaceStart v-else />
  </ErrorBoundary>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import { useRaceSteps } from "../../composables/useRaceSteps.js"
import ErrorBoundary from "../common/ErrorBoundary.vue"
import StepPath from "../race/StepPath.vue"
import CompactRaceCars from "./CompactRaceCars.vue"
import CompactRaceFormation from "./CompactRaceFormation.vue"
import CompactRaceBehavior from "./CompactRaceBehavior.vue"
import CompactRaceStart from "./CompactRaceStart.vue"
const stores = useStores()
const layout = stores.uiLayout.state
const { go } = useRaceSteps(stores)
</script>
