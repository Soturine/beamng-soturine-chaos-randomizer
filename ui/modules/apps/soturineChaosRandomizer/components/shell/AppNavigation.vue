<template>
  <nav class="scr-nav" role="tablist" :aria-label="t('app.name')"
    v-bng-scoped-nav="{ type: 'container', wrapNavigation: 'horizontal' }"
    v-bng-on-ui-nav:tab_l="() => step(-1)" v-bng-on-ui-nav:tab_r="() => step(1)">
    <button v-for="tab in tabs" :key="tab" type="button" role="tab" bng-nav-item
      :class="{ 'is-active': active === tab }" :aria-selected="active === tab"
      @click="$emit('select', tab)">{{ t(`nav.${tab}`) }}</button>
  </nav>
</template>
<script setup>
import { vBngOnUiNav, vBngScopedNav } from "@/common/directives"
import { useStores } from "../../stores/index.js"
const props = defineProps({ active: { type: String, required: true } })
const emit = defineEmits(["select"])
const { i18n: { t } } = useStores()
// Settings open from the gear; the shoulder buttons still reach them.
const tabs = ["chaos", "garage", "race"]
const reachable = [...tabs, "settings"]
function step(delta) {
  emit("select", reachable[(reachable.indexOf(props.active) + delta + reachable.length) % reachable.length])
}
</script>
