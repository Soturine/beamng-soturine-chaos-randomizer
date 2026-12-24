<template>
  <div class="scr-formations" :class="{ 'is-expanded': expanded }" role="radiogroup" :aria-label="t('race.formation')">
    <button v-for="mode in shown" :key="mode" type="button" role="radio" bng-nav-item
      :aria-checked="modelValue === mode" :class="{ 'is-active': modelValue === mode }"
      :aria-label="t(`race.formationValue.${mode}`)" @click="$emit('update:modelValue', mode)">
      <FormationDrawing :mode="mode" :opponents="opponents" :player="player" />
      <span>{{ t(`race.formationValue.${mode}`) }}</span>
    </button>
  </div>
  <div class="scr-formation-key">
    <small><i :class="{ 'is-outline': !player }" aria-hidden="true"></i>{{ t(player ? 'race.originIsPlayer' : 'race.originIsCamera') }}</small>
    <button type="button" class="is-link" :aria-expanded="String(expanded)" @click="expanded = !expanded">{{ t(expanded ? 'race.fewerFormations' : 'race.moreFormations') }}</button>
  </div>
</template>
<script setup>
import { computed, ref } from "vue"
import { useStores } from "../../stores/index.js"
import { RACE_FORMATION_CODES } from "../../services/raceProtocol.js"
import FormationDrawing from "./FormationDrawing.vue"
const props = defineProps({ modelValue: { type: String, required: true }, opponents: { type: Number, default: 3 }, player: Boolean })
defineEmits(["update:modelValue"])
const { i18n: { t } } = useStores()
const COMMON = ["GRID", "LINE", "SINGLE_FILE_BEHIND", "RADIAL"]
const OTHERS = RACE_FORMATION_CODES.filter(mode => !COMMON.includes(mode))
const expanded = ref(false)
// A chosen formation is always visible, also when the list is short.
const shown = computed(() => expanded.value ? [...COMMON, ...OTHERS]
  : COMMON.includes(props.modelValue) ? COMMON : [props.modelValue, ...COMMON.slice(0, 3)])
</script>
