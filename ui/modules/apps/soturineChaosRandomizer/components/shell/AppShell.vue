<template>
  <section
    ref="root"
    class="scr-app bngApp"
    :class="[{ 'is-normal': layout.mode === 'normal', 'is-compact': layout.mode === 'compact', 'is-user-sized': layout.mode === 'normal' && layout.normalSizePinned, 'is-reduced-motion': layout.reducedMotion }, `scr-width-${widthClass}`]"
    :style="geometryStyle"
    :data-layout-mode="layout.mode"
    bng-ui-scope="soturine-chaos-randomizer"
    v-bng-scoped-nav="{ scopeId: 'soturine-chaos-randomizer', type: 'container', preferAutoFocus: true }"
    v-bng-on-ui-nav:back="back"
  >
    <AppHeader @toggle-compact="toggleCompact" @settings="toggleSettings" />
    <AppNavigation :active="layout.activeTab" @select="selectTab" />
    <CompatibilityBadge />
    <OperationProgress @cancel="cancel" />

    <section :class="layout.compact ? 'scr-compact-layout' : 'scr-normal-layout'" :aria-label="t(`nav.${layout.activeTab}`)">
      <main ref="body" :key="layout.mode" :class="layout.compact ? 'scr-compact' : 'scr-body'" bng-nav-scroll>
        <ErrorBoundary :key="layout.activeTab" :scope="`tab:${layout.activeTab}`" :area-key="`nav.${layout.activeTab}`"
          :back-key="layout.activeTab === 'chaos' ? '' : 'errors.backToChaos'" @back="selectTab('chaos')">
          <component :is="VIEWS[layout.compact ? 'compact' : 'normal'][layout.activeTab]" v-bind="viewListeners" />
        </ErrorBoundary>
      </main>
    </section>
    <GlobalStatus @details="toggleDetails" />
    <OperationDetailsDrawer />
    <ConfirmDialog />
  </section>
</template>

<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from "vue"
import { vBngOnUiNav, vBngScopedNav } from "@/common/directives"
import { useStores } from "../../stores/index.js"
import { useResponsiveLayout, widthClassFor } from "../../composables/useResponsiveLayout.js"
import { confirmDialog } from "../../services/dialogs.js"
import AppHeader from "./AppHeader.vue"
import AppNavigation from "./AppNavigation.vue"
import CompatibilityBadge from "./CompatibilityBadge.vue"
import OperationProgress from "./OperationProgress.vue"
import GlobalStatus from "./GlobalStatus.vue"
import OperationDetailsDrawer from "./OperationDetailsDrawer.vue"
import ConfirmDialog from "../common/ConfirmDialog.vue"
import ErrorBoundary from "../common/ErrorBoundary.vue"
import ChaosPanel from "../chaos/ChaosPanel.vue"
import GaragePanel from "../garage/GaragePanel.vue"
import RacePanel from "../race/RacePanel.vue"
import SettingsPanel from "../settings/SettingsPanel.vue"
import CompactChaos from "../compact/CompactChaos.vue"
import CompactGarage from "../compact/CompactGarage.vue"
import CompactRace from "../compact/CompactRace.vue"
import CompactSettings from "../compact/CompactSettings.vue"

// The compact mode has its own content for every tab, not a scaled normal view.
const VIEWS = Object.freeze({
  normal: { chaos: ChaosPanel, garage: GaragePanel, race: RacePanel, settings: SettingsPanel },
  compact: { chaos: CompactChaos, garage: CompactGarage, race: CompactRace, settings: CompactSettings },
})

const stores = useStores()
const layout = stores.uiLayout.state
const { t } = stores.i18n
const root = ref(null)
const body = ref(null)
// A new tab or step starts at its top, wherever the previous one was scrolled.
watch(() => [layout.activeTab, layout.raceStep], () => { if (body.value) body.value.scrollTop = 0 }, { flush: "post" })
// The preview is drawn on the ground of the game: it goes away with the Events tab.
function hidePreview() {
  if (stores.race.state.racePreview?.enabled) stores.command.send("previewLineupSpawn", [{ previewEnabled: false }])
}
watch(() => layout.activeTab, (_, previous) => { if (previous === "race") hidePreview() })
onUnmounted(hidePreview)
useResponsiveLayout(root, stores.uiLayout)
// Defence in depth for the clipped shell: if anything scrolls the shell itself
// (not the body), put the header and tabs back in view.
const keepShellInView = event => {
  const target = event.target
  if ((target === root.value || target?.classList?.contains("scr-normal-layout")) && target.scrollTop !== 0) {
    target.scrollTop = 0
  }
}
onMounted(() => root.value?.addEventListener("scroll", keepShellInView, true))
onUnmounted(() => root.value?.removeEventListener("scroll", keepShellInView, true))

const widthClass = computed(() => widthClassFor(layout.width))
const preferredSize = computed(() => stores.uiLayout.preferredSize(layout.activeTab))
const normalMinimum = computed(() => stores.uiLayout.normalMinimum())
const geometryStyle = computed(() => {
  const style = {
    "--scr-target-width": `${preferredSize.value.width}px`,
    "--scr-normal-min-width": `${normalMinimum.value.width}px`,
    "--scr-normal-min-height": `${normalMinimum.value.height}px`,
  }
  if (Number.isFinite(preferredSize.value.height)) {
    style["--scr-target-height"] = `${preferredSize.value.height}px`
  }
  return style
})

const lastTab = ref("chaos")
function selectTab(tab) {
  if (tab !== "settings") lastTab.value = tab
  stores.uiLayout.setTab(tab)
}
// The gear opens the settings and, pressed again, returns to where the player was.
const toggleSettings = () => selectTab(layout.activeTab === "settings" ? lastTab.value : "settings")
const viewListeners = computed(() => layout.compact && layout.activeTab === "settings" ? { onExpand: toggleCompact } : {})
async function toggleCompact() {
  const next = !layout.compact
  stores.uiLayout.setCompact(next)
  await nextTick()
  stores.uiLayout.noteGeometryApplied(layout.activeTab)
  stores.command.send("setUICompactMode", [next ? "collapsed" : "expanded"])
}
function toggleDetails() { stores.uiLayout.toggleDetails() }
async function cancel() { if (await confirmDialog(layout, t("status.cancelSafe"), t("status.cancelConfirm"))) stores.command.send("cancelCurrentOperation") }
function back() { if (layout.dialog) return; if (layout.detailsOpenByTab[layout.activeTab]) stores.uiLayout.toggleDetails(layout.activeTab); else if (layout.activeTab !== "chaos") selectTab(layout.activeTab === "settings" ? lastTab.value : "chaos") }
</script>
