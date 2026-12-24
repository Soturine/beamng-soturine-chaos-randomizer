<template>
  <article class="scr-competitor" :class="`is-${tone}`" bng-nav-item>
    <header>
      <span class="scr-position">{{ competitor.position || competitor.index }}</span>
      <input v-model="name" :aria-label="t('common.rename')" :placeholder="t('race.carNumber', { index: competitor.index })" maxlength="80" @change="rename" />
      <span class="scr-state-label">{{ t(`race.slotState.${stateCode}`) }}</span>
      <span class="scr-order">
        <button type="button" class="is-icon" :aria-label="t('race.moveUp')" :title="t('race.moveUp')" @click="$emit('move', competitor, -1)"><i class="scr-chevron is-up" aria-hidden="true"></i></button>
        <button type="button" class="is-icon" :aria-label="t('race.moveDown')" :title="t('race.moveDown')" @click="$emit('move', competitor, 1)"><i class="scr-chevron" aria-hidden="true"></i></button>
      </span>
    </header>
    <small v-if="recoveryLabel" class="scr-slot-recovery">{{ recoveryLabel }}</small>
    <div v-if="competitor.warning && stateCode === 'failed'" class="scr-banner is-warning">{{ resultLabel(competitor.failureCode || 'warning', false) }}</div>
    <div v-if="technical && technicalAvailable" class="scr-technical-details">
      <div class="scr-slot-readiness" :aria-label="t('race.readiness')">
        <span>{{ t('race.readiness.generated') }}: {{ readinessValue(competitor.generationReady) }}</span>
        <span>{{ t('race.readiness.placed') }}: {{ readinessValue(competitor.placementReady) }}</span>
        <span>{{ t('race.readiness.drivable') }}: {{ readinessValue(competitor.drivable) }}</span>
        <span>{{ t('race.readiness.ai') }}: {{ readinessValue(competitor.aiReady) }}</span>
      </div>
      <div class="scr-tech-grid">
        <span>{{ t('technical.modelId') }}: <code>{{ competitor.modelKey || '—' }}</code></span>
        <span>{{ t('technical.configurationId') }}: <code>{{ competitor.configuration || '—' }}</code></span>
        <span>{{ t('technical.seed') }}: <code>{{ competitor.derivedSeed || competitor.seed || '—' }}</code></span>
        <span v-if="competitor.acceptedVehicleId">{{ t('technical.vehicleId') }}: <code>{{ competitor.acceptedVehicleId }}</code></span>
        <span v-if="competitor.managedHandle">{{ t('technical.managedHandle') }}: <code>{{ competitor.managedHandle }}</code></span>
        <span v-if="competitor.policyDecision?.ruleId">{{ t('technical.policyRule') }}: <code>{{ competitor.policyDecision.ruleId }}</code></span>
        <span v-if="competitor.aiDispatch?.dispatchResult">{{ t('technical.aiDispatch') }}: <code>{{ competitor.aiDispatch.dispatchResult }}</code></span>
      </div>
      <button v-if="competitor.managedHandle" type="button" @click="$emit('remove', competitor)">{{ t('common.remove') }}</button>
    </div>
    <div v-if="stateCode === 'failed'" class="scr-actions">
      <button type="button" @click="$emit('failure', competitor, 'retry')">{{ t('common.retry') }}</button>
      <button type="button" @click="$emit('failure', competitor, 'fallback')">{{ t('race.useOfficialFallback') }}</button>
      <button type="button" @click="$emit('failure', competitor, 'skip')">{{ t('race.skip') }}</button>
      <button type="button" @click="$emit('failure', competitor, 'stop')">{{ t('common.stop') }}</button>
    </div>
  </article>
</template>

<script setup>
import { computed, ref, watch } from "vue"
import { useStores } from "../../stores/index.js"
const props = defineProps({ competitor: { type: Object, required: true }, technical: Boolean })
const emit = defineEmits(["move", "failure", "remove", "rename"])
const { i18n: { t, resultLabel } } = useStores()
// The stored "Competitor N" only means "no car yet"; the card says it in the player's language.
const shownName = value => /^Competitor \d+$/.test(value || "") ? "" : value || ""
const name = ref(shownName(props.competitor.name))
const stateCode = computed(() => props.competitor.phase || props.competitor.status || "planned")
const tone = computed(() => stateCode.value === "failed" ? "failed"
  : ["ready", "ready_with_warnings"].includes(stateCode.value) ? "ready" : "pending")
const technicalAvailable = computed(() => props.competitor.modelKey || props.competitor.configuration || props.competitor.seed)
const recoveryLabel = computed(() => {
  const recovery = props.competitor.recovery
  if (!recovery || stateCode.value === "failed") return ""
  if (recovery.action === "fallback") return t("race.recovery.fallback")
  const terminal = ["ready", "ready_with_warnings", "partial", "skipped", "cancelled", "removed"]
  return terminal.includes(stateCode.value) ? ""
    : t("race.recovery.retry", { attempt: Number(props.competitor.attemptCount || 0) + 1 })
})
const readinessValue = value => t(value === true ? "race.readinessValue.ready"
  : value === false ? "race.readinessValue.notReady" : "race.readinessValue.unknown")
watch(() => props.competitor.name, value => { name.value = shownName(value) })
const rename = () => name.value && emit("rename", props.competitor, name.value)
</script>
