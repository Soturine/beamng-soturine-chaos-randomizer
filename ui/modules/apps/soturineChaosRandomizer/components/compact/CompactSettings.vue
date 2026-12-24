<template>
  <ScrSelect :model-value="selected" :label="t('settings.locale')" :items="items" @update:model-value="choose" />
  <button type="button" @click="$emit('expand')">{{ t('settings.openAll') }}</button>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import { useLocaleChoice } from "../../composables/useLocaleChoice.js"
import ScrSelect from "../common/ScrSelect.vue"
defineEmits(["expand"])
const stores = useStores()
const { t } = stores.i18n
const { selected, items, choose } = useLocaleChoice(stores)
</script>
