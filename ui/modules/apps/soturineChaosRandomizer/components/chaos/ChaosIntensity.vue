<template>
  <label class="scr-range">
    <span>{{ t('chaos.intensity') }}</span>
    <output>{{ t(`chaos.level.${level}`) }} <b>{{ value }}%</b></output>
    <input type="range" min="0" max="100" step="1" :value="value" :disabled="core.busy" :style="{ '--scr-fill': `${value}%` }"
      @input="draft = Number($event.target.value)" @change="commit" />
  </label>
</template>
<script setup>
import { computed, ref } from "vue"
import { useStores } from "../../stores/index.js"
const stores = useStores()
const core = stores.core.state
const settings = stores.settings.state
const { t } = stores.i18n
// The label follows the thumb while dragging; the setting is sent once, on release.
const draft = ref(null)
const value = computed(() => draft.value ?? Number(settings.chaos ?? 75))
const level = computed(() => value.value >= 100 ? "max" : value.value > 65 ? "strong" : value.value > 30 ? "medium" : "light")
async function commit(event) {
  const chaos = Number(event.target.value)
  draft.value = chaos
  try { await stores.command.send("updateSettings", [{ chaos }]) } finally {
    settings.chaos = chaos
    draft.value = null
  }
}
</script>
