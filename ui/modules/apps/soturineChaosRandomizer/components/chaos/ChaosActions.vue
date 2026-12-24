<template>
  <div class="scr-primary-actions">
    <button v-for="item in items" :key="item.action" type="button" :class="{ 'is-hot': item.hot }"
      :disabled="blocked(item.action)" @click="run(item.action)">
      <strong>{{ t(item.label) }}</strong><small v-if="!compact">{{ t(item.help) }}</small>
    </button>
  </div>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
defineProps({ compact: Boolean })
const stores = useStores()
const core = stores.core.state
const settings = stores.settings.state
const { t } = stores.i18n
const items = [
  { action: "fullRandom", label: "chaos.fullRandom", help: "chaos.fullRandomHelp", hot: true },
  { action: "randomConfig", label: "chaos.randomCar", help: "chaos.randomCarHelp" },
  { action: "scramble", label: "chaos.scramble", help: "chaos.scrambleHelp" },
]
const blocked = action => core.busy || core.capabilities?.[action] === false
const run = action => stores.command.send("runAction", [action, { ...settings }])
</script>
