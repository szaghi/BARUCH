// docs/.vitepress/theme/index.ts
// The BARUCH identity (custom.css: the Rinko tokens, docs/brand/), the home page's pills under the headline
// (HomePills.vue, in the hero's home-hero-info-after slot) and the layout of the home sections and of the infographics
// (home.css).
import DefaultTheme from 'vitepress/theme-without-fonts'
import { h } from 'vue'
import HomePills from './HomePills.vue'
import './fonts.css'
import './custom.css'
import './home.css'

const Layout = {
  setup() {
    return () => h(DefaultTheme.Layout, null, { 'home-hero-info-after': () => h(HomePills) })
  },
}

export default { extends: DefaultTheme, Layout }
