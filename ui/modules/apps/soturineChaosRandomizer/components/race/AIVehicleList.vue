<template>
  <div v-if="vehicles.length" class="scr-managed-ai">
    <article v-for="vehicle in vehicles" :key="vehicle.handle">
      <strong>{{ vehicle.name || t('race.managedVehicle') }}</strong>
      <span>{{ t(`race.aiState.${vehicle.status || 'idle'}`) }}<template v-if="vehicle.detail"> · {{ vehicle.detail }}</template></span>
      <div v-if="vehicle.percent !== null" class="scr-progress-track" role="progressbar" :aria-label="vehicle.name || t('race.managedVehicle')" aria-valuemin="0" aria-valuemax="100" :aria-valuenow="vehicle.percent"><i :style="{ width: `${vehicle.percent}%` }"></i></div>
    </article>
  </div>
</template>

<script setup>
import { computed } from "vue"
import { useStores } from "../../stores/index.js"
import { aiFinishTime, isActiveAI } from "../../services/raceProtocol.js"

const stores = useStores()
const { t } = stores.i18n
// Finished cars first, in finishing order; the others keep the lineup order.
const vehicles = computed(() => [...(stores.race.state.aiDirector?.vehicles || [])]
  .sort((left, right) => (left.finishPosition || Infinity) - (right.finishPosition || Infinity) || 0)
  .map(vehicle => {
    const moving = isActiveAI(vehicle) && Number.isFinite(vehicle.progress)
    let detail = ""
    if (vehicle.finishPosition) {
      detail = t("race.aiFinish", { position: vehicle.finishPosition, time: aiFinishTime(vehicle.elapsed) })
    } else if (moving) {
      detail = vehicle.laps > 0 ? t("race.aiLaps", { lap: vehicle.laps + 1 }) : ""
    }
    return { ...vehicle, detail, percent: moving ? Math.round(vehicle.progress * 100) : null }
  }))
</script>
