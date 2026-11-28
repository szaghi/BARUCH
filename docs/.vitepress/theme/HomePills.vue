<!-- docs/.vitepress/theme/HomePills.vue
     The home page's quick links: small pills right under the headline (the hero's name and text), before the tagline,
     the actions and the mark. Rendered in the home-hero-info-after slot (index.ts) and moved under the headline by
     home.css (the hero's column is a flex column there). The links are the page's own: `pills:` in docs/index.md's
     frontmatter, each { text, link }, the first drawn in the brand colour; an external link opens in a new tab. -->
<script setup lang="ts">
import { computed } from 'vue'
import { useData, withBase } from 'vitepress'

interface Pill { text: string; link: string }

const { frontmatter } = useData()
const pills = computed<Pill[]>(() => frontmatter.value.pills ?? [])
const external = (link: string) => /^https?:\/\//.test(link)
</script>

<template>
  <nav v-if="pills.length" class="baruch-pills" aria-label="Documentation sections">
    <a v-for="(p, k) in pills" :key="p.link" class="baruch-pill" :class="{ brand: k === 0 }"
       :href="external(p.link) ? p.link : withBase(p.link)"
       :target="external(p.link) ? '_blank' : undefined" :rel="external(p.link) ? 'noreferrer' : undefined">
      {{ p.text }}
    </a>
  </nav>
</template>
