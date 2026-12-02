<script setup lang="ts">
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { Cpu, Eye, EyeOff, KeyRound, Server, ShieldCheck, Sparkles } from 'lucide-vue-next'
import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardDescription, CardFooter, CardHeader, CardTitle } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import type { AiProviderPreset, AiSettings } from '@/api/settings'

const props = defineProps<{
  settings: AiSettings
  providers: AiProviderPreset[]
  isReady: boolean
  isSaving: boolean
  apiKeyConfigured: boolean
}>()

const emit = defineEmits<{
  (e: 'save'): void
  (e: 'test'): void
  (e: 'select-provider', providerId: string): void
}>()

const { t } = useI18n()
const showApiKey = ref(false)

const selectedId = computed(() => props.settings.AI_PROVIDER || 'custom')
const selectedProvider = computed(() =>
  props.providers.find((provider) => provider.id === selectedId.value)
)
const modelSuggestions = computed(() => selectedProvider.value?.models ?? [])
const isCustomProvider = computed(() => selectedId.value === 'custom')
const keyConfigured = computed(() => props.apiKeyConfigured)

function selectProvider(providerId: string) {
  emit('select-provider', providerId)
}

function providerInitial(label: string) {
  return (label || '?').trim().slice(0, 1).toUpperCase()
}
</script>

<template>
  <div class="space-y-6">
    <Card class="border-slate-200 shadow-sm">
      <CardHeader class="space-y-1">
        <CardTitle class="flex items-center gap-2 text-lg">
          <Sparkles class="size-5 text-primary" />
          {{ t('settings.ai.providerTitle') }}
        </CardTitle>
        <CardDescription>{{ t('settings.ai.providerDescription') }}</CardDescription>
      </CardHeader>
      <CardContent>
        <div
          v-if="!isReady"
          class="rounded-lg border border-dashed border-slate-300 py-10 text-center text-sm text-slate-500"
        >
          {{ t('settings.ai.loading') }}
        </div>
        <div v-else class="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
          <button
            v-for="provider in providers"
            :key="provider.id"
            type="button"
            class="group flex h-full flex-col gap-2 rounded-xl border p-4 text-left transition-all focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
            :class="selectedId === provider.id
              ? 'border-primary bg-primary/5 shadow-[0_0_0_1px_hsl(var(--primary))]'
              : 'border-slate-200 bg-white hover:border-slate-300 hover:shadow-sm'"
            @click="selectProvider(provider.id)"
          >
            <div class="flex items-start justify-between gap-2">
              <span
                class="flex size-9 shrink-0 items-center justify-center rounded-lg text-sm font-bold text-white"
                :class="selectedId === provider.id ? 'bg-primary' : 'bg-slate-400 group-hover:bg-slate-500'"
              >
                {{ providerInitial(provider.label) }}
              </span>
              <Badge v-if="selectedId === provider.id" variant="default" class="gap-1">
                <ShieldCheck class="size-3" />
                {{ t('settings.ai.selected') }}
              </Badge>
              <Badge v-else-if="provider.supports_vision" variant="secondary" class="gap-1">
                <Cpu class="size-3" />
                {{ t('settings.ai.vision') }}
              </Badge>
            </div>
            <div class="space-y-1">
              <p class="text-sm font-semibold text-slate-900">{{ provider.label }}</p>
              <p class="text-xs leading-relaxed text-slate-500">{{ provider.note }}</p>
            </div>
            <p v-if="provider.base_url" class="truncate font-mono text-[11px] text-slate-400">
              {{ provider.base_url }}
            </p>
          </button>
        </div>
      </CardContent>
    </Card>

    <Card class="border-slate-200 shadow-sm">
      <CardHeader class="space-y-1">
        <CardTitle class="flex items-center gap-2 text-lg">
          <Server class="size-5 text-primary" />
          {{ t('settings.ai.connectionTitle') }}
        </CardTitle>
        <CardDescription>{{ t('settings.ai.connectionDescription') }}</CardDescription>
      </CardHeader>
      <form class="contents" @submit.prevent="emit('save')">
        <CardContent class="space-y-5">
        <div class="grid gap-2">
          <Label for="ai-base-url">{{ t('settings.ai.baseUrl') }}</Label>
          <Input
            id="ai-base-url"
            v-model="settings.OPENAI_BASE_URL"
            :placeholder="isCustomProvider ? 'https://your-gateway.example.com/v1' : (selectedProvider?.base_url || '')"
            class="font-mono text-[13px]"
          />
          <p class="text-xs text-slate-500">
            {{ t('settings.ai.baseUrlHint') }}
          </p>
        </div>

        <div class="grid gap-2">
          <Label for="ai-api-key" class="flex items-center gap-2">
            <KeyRound class="size-4 text-slate-400" />
            {{ t('settings.ai.apiKey') }}
          </Label>
          <div class="flex gap-2">
            <Input
              id="ai-api-key"
              v-model="settings.OPENAI_API_KEY"
              :type="showApiKey ? 'text' : 'password'"
              :placeholder="t('settings.ai.keyPlaceholder')"
              class="font-mono text-[13px]"
              autocomplete="off"
            />
            <Button
              type="button"
              variant="outline"
              size="icon"
              :title="showApiKey ? t('settings.ai.hideKey') : t('settings.ai.showKey')"
              @click="showApiKey = !showApiKey"
            >
              <EyeOff v-if="showApiKey" class="size-4" />
              <Eye v-else class="size-4" />
            </Button>
          </div>
          <p class="text-xs" :class="keyConfigured ? 'text-emerald-600' : 'text-slate-500'">
            {{ keyConfigured ? t('settings.ai.keyConfigured') : t('settings.ai.keyMissing') }}
          </p>
        </div>

        <div class="grid gap-2">
          <Label for="ai-model">{{ t('settings.ai.modelName') }}</Label>
          <Input
            id="ai-model"
            v-model="settings.OPENAI_MODEL_NAME"
            list="ai-model-suggestions"
            placeholder="gpt-4o-mini"
            class="font-mono text-[13px]"
          />
          <datalist id="ai-model-suggestions">
            <option v-for="model in modelSuggestions" :key="model" :value="model" />
          </datalist>
          <p v-if="modelSuggestions.length" class="text-xs text-slate-500">
            {{ t('settings.ai.modelHint') }}
          </p>
        </div>

        <div class="grid gap-2">
          <Label for="ai-proxy">{{ t('settings.ai.proxy') }}</Label>
          <Input
            id="ai-proxy"
            v-model="settings.PROXY_URL"
            placeholder="http://127.0.0.1:7890"
            class="font-mono text-[13px]"
          />
          <p class="text-xs text-slate-500">{{ t('settings.ai.proxyHint') }}</p>
        </div>
        </CardContent>
        <CardFooter class="flex flex-wrap gap-2">
          <Button type="button" variant="outline" :disabled="isSaving || !isReady" @click="emit('test')">
            {{ t('settings.ai.testConnection') }}
          </Button>
          <Button type="submit" :disabled="isSaving || !isReady">
            {{ t('settings.ai.save') }}
          </Button>
        </CardFooter>
      </form>
    </Card>
  </div>
</template>
