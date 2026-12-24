<template>
  <div class="scr-picker">
    <button type="button" class="is-icon" :aria-label="t('common.previous')" :title="t('common.previous')" :disabled="disabled" @click="$emit('step', -1)">‹</button>
    <div aria-live="polite"><slot /></div>
    <button type="button" class="is-icon" :aria-label="t('common.next')" :title="t('common.next')" :disabled="disabled" @click="$emit('step', 1)">›</button>
  </div>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
defineProps({ disabled: Boolean })
defineEmits(["step"])
const { i18n: { t } } = useStores()
</script>
