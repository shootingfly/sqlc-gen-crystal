import { defineConfig, type HeadConfig } from 'vitepress'
import { groupIconMdPlugin, groupIconVitePlugin } from 'vitepress-plugin-group-icons'
import llmstxt from 'vitepress-plugin-llms'
import { treePlugin } from './tree'

const version = '1.1.0'
// Deployed to GitHub Pages at https://shootingfly.github.io/sqlc-gen-crystal/
const base = '/sqlc-gen-crystal/'
const site = 'https://shootingfly.github.io/sqlc-gen-crystal/'
const repo = 'https://github.com/shootingfly/sqlc-gen-crystal'
const summaryZh =
  'crsql 把带名字的 SQL 查询变成经过类型检查的 Crystal 方法，支持 PostgreSQL、MySQL 和 SQLite。它是 sqlc 的插件，运行时只需要数据库驱动。'
const summary =
  'crsql turns named SQL queries into type-checked Crystal methods for PostgreSQL, MySQL and SQLite. A sqlc plugin with nothing to load at runtime but your database driver.'

// The menus, in both languages: [English, Chinese, page].
const menus: [string, string, [string, string, string][]][] = [
  ['Getting Started', '入门', [
    ['Why crsql?', '为什么用 crsql？', '/guide/introduction'],
    ['Installation', '安装', '/guide/installation'],
    ['Quick Start', '快速开始', '/guide/quick-start'],
    ['Add to an Existing App', '接入已有项目', '/guide/existing-app'],
    ['Cheat Sheet', '速查表', '/guide/cheatsheet'],
  ]],
  ['Writing Queries', '写查询', [
    ['Queries', '编写查询', '/guide/queries'],
    ['Parameters', '参数', '/guide/parameters'],
    ['Results', '结果', '/guide/results'],
    ['Query Recipes', '查询示例', '/guide/recipes'],
    ['Batches & Bulk Import', '批量操作与导入', '/guide/batches'],
  ]],
  ['Running Queries', '执行查询', [
    ['Connections', '连接', '/guide/connections'],
    ['Transactions', '事务', '/guide/transactions'],
    ['Error Handling', '错误处理', '/guide/errors'],
    ['Timeouts & Cancellation', '超时与取消', '/guide/timeouts'],
    ['Logging & Metrics', '日志与监控', '/guide/observing'],
  ]],
  ['Databases', '数据库', [
    ['PostgreSQL', 'PostgreSQL', '/guide/postgresql'],
    ['MySQL', 'MySQL', '/guide/mysql'],
    ['SQLite', 'SQLite', '/guide/sqlite'],
    ['Feature Support', '功能支持', '/reference/support'],
  ]],
  ['Reference', '参考', [
    ['Commands', '命令', '/reference/cli'],
    ['sqlc.yaml', 'sqlc.yaml', '/reference/configuration'],
    ['Custom Types', '自定义类型', '/reference/types'],
  ]],
  ['Production', '生产环境', [
    ['Deployment', '部署', '/guide/deployment'],
    ['Troubleshooting', '常见问题排查', '/guide/troubleshooting'],
  ]],
  ['Help', '帮助', [
    ['Coming From sqlc for Go', '从 Go 版 sqlc 过来', '/compare/sqlc-go'],
    ['FAQ', '常见问题', '/faq'],
    ['Contributing', '参与开发', '/contributing'],
  ]],
]

function navigation(lang: 'en' | 'zh') {
  const zh = lang === 'zh'
  const prefix = zh ? '/zh' : ''
  const t = (en: string, chinese: string) => (zh ? chinese : en)
  return {
    nav: [
      { text: t('Guide', '指南'), link: `${prefix}/guide/introduction`, activeMatch: `^${prefix}/guide/` },
      { text: t('Reference', '参考'), link: `${prefix}/reference/cli`, activeMatch: `^${prefix}/reference/` },
      { text: t('Cheat Sheet', '速查表'), link: `${prefix}/guide/cheatsheet` },
      {
        text: `v${version}`,
        items: [
          { text: t('Changelog', '更新日志'), link: zh ? '/zh/changelog' : `${repo}/blob/main/CHANGELOG.md` },
          { text: t('Releases', '发布版本'), link: `${repo}/releases` },
          { text: t('Contributing', '参与开发'), link: `${prefix}/contributing` },
        ],
      },
    ],
    sidebar: menus.map(([en, chinese, items]) => ({
      text: t(en, chinese),
      items: items.map(([title, chineseTitle, link]) => ({ text: t(title, chineseTitle), link: prefix + link })),
    })),
    editLink: {
      pattern: `${repo}/edit/main/website/:path`,
      text: t('Edit this page on GitHub', '在 GitHub 上编辑此页'),
    },
  }
}

export default defineConfig({
  title: 'crsql',
  titleTemplate: ':title | crsql',
  description: summary,
  locales: {
    root: {
      label: 'English',
      lang: 'en-US',
      themeConfig: {
        ...navigation('en'),
        outline: { level: [2, 3], label: 'On this page' },
        footer: {
          message: 'Released under the MIT License.',
          copyright: 'Copyright © Shootingfly and crsql contributors',
        },
      },
    },
    zh: {
      label: '简体中文',
      lang: 'zh-CN',
      description: summaryZh,
      themeConfig: {
        ...navigation('zh'),
        outline: { level: [2, 3], label: '本页目录' },
        docFooter: { prev: '上一页', next: '下一页' },
        lastUpdated: { text: '最后更新' },
        darkModeSwitchLabel: '外观',
        lightModeSwitchTitle: '切换到浅色',
        darkModeSwitchTitle: '切换到深色',
        sidebarMenuLabel: '菜单',
        returnToTopLabel: '回到顶部',
        langMenuLabel: '切换语言',
        skipToContentLabel: '跳到正文',
        notFound: {
          title: '页面不存在',
          quote: '链接可能写错了，或者页面已经移走。',
          linkLabel: '回到首页',
          linkText: '回到首页',
        },
        footer: {
          message: '基于 MIT 许可证发布。',
          copyright: 'Copyright © Shootingfly 与 crsql 贡献者',
        },
      },
    },
  },
  base,
  cleanUrls: true,
  lastUpdated: true,
  sitemap: {
    hostname: site,
  },
  head: [
    ['link', { rel: 'icon', type: 'image/svg+xml', href: `${base}logo.svg` }],
    ['link', { rel: 'apple-touch-icon', href: `${base}apple-touch-icon.png` }],
    ['meta', { name: 'theme-color', content: '#2b5fd9' }],
    ['meta', { property: 'og:type', content: 'website' }],
    ['meta', { property: 'og:site_name', content: 'crsql' }],
    ['meta', { property: 'og:image', content: `${site}og-image.png` }],
    ['meta', { property: 'og:image:width', content: '1200' }],
    ['meta', { property: 'og:image:height', content: '630' }],
    ['meta', { name: 'twitter:card', content: 'summary_large_image' }],
    ['meta', { name: 'twitter:image', content: `${site}og-image.png` }],
    [
      'script',
      { type: 'application/ld+json' },
      JSON.stringify({
        '@context': 'https://schema.org',
        '@type': 'SoftwareSourceCode',
        name: 'crsql',
        description: summary,
        url: site,
        codeRepository: repo,
        programmingLanguage: 'Crystal',
        license: 'https://opensource.org/licenses/MIT',
        version,
      }),
    ],
  ],
  // Per-page canonical URL and social preview text, so search engines index
  // the GitHub Pages address rather than any other copy.
  transformHead({ pageData, title, description }) {
    const path = pageData.relativePath.replace(/(^|\/)index\.md$/, '$1').replace(/\.md$/, '')
    const url = site + path
    const pageTitle = pageData.frontmatter.layout === 'home' ? pageData.title : title
    // Changelogs aside, every page exists in both languages.
    const english = path.replace(/^zh\//, '')
    const translated = english !== 'changelog' && pageData.relativePath !== '404.md'
    return [
      ['link', { rel: 'canonical', href: url }],
      ...(translated
        ? ([
            ['link', { rel: 'alternate', hreflang: 'en', href: site + english }],
            ['link', { rel: 'alternate', hreflang: 'zh-CN', href: `${site}zh/${english}` }],
          ] as HeadConfig[])
        : []),
      ['meta', { property: 'og:url', content: url }],
      ['meta', { property: 'og:title', content: pageTitle }],
      ['meta', { property: 'og:description', content: description }],
      ['meta', { name: 'twitter:title', content: pageTitle }],
      ['meta', { name: 'twitter:description', content: description }],
    ]
  },
  markdown: {
    theme: { light: 'github-light', dark: 'github-dark' },
    lineNumbers: false,
    config(md) {
      md.use(groupIconMdPlugin)
      md.use(treePlugin)
    },
  },
  vite: {
    plugins: [
      groupIconVitePlugin({
        customIcon: {
          '.cr': 'vscode-icons:file-type-crystal',
          crystal: 'vscode-icons:file-type-crystal',
          'shard.yml': 'vscode-icons:file-type-yaml-official',
        },
      }),
      llmstxt({ ignoreFiles: ['zh/**'] }), // English only, to keep it short
    ],
  },
  themeConfig: {
    logo: '/logo.svg',
    search: {
      provider: 'local',
      options: {
        miniSearch: {
          options: {
            // The default tokenizer splits on spaces, which Chinese doesn't have.
            // This runs in the browser too, so it can't use anything outside itself.
            tokenize: (text: string) => {
              const words = text.split(/[\n\r\p{Z}\p{P}]+/u).filter(Boolean)
              return words.flatMap((word) => {
                if (!/\p{Script=Han}/u.test(word)) return [word]
                const parts = word.match(/\p{Script=Han}+|[^\p{Script=Han}]+/gu) ?? []
                return parts.flatMap((part) =>
                  /\p{Script=Han}/u.test(part) && part.length > 2
                    ? Array.from({ length: part.length - 1 }, (_, i) => part.slice(i, i + 2))
                    : [part],
                )
              })
            },
          },
        },
        locales: {
          zh: {
            translations: {
              button: { buttonText: '搜索', buttonAriaLabel: '搜索' },
              modal: {
                displayDetails: '显示详情',
                resetButtonTitle: '清除',
                backButtonTitle: '关闭',
                noResultsText: '没有找到',
                footer: { selectText: '选择', navigateText: '切换', closeText: '关闭' },
              },
            },
          },
        },
      },
    },
    socialLinks: [{ icon: 'github', link: repo }],
  },
})
