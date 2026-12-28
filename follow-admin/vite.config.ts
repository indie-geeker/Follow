import { defineConfig, loadEnv } from 'vite'
import vue from '@vitejs/plugin-vue'
import { fileURLToPath, URL } from 'node:url'

// https://vite.dev/config/
export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, '.', '')
  const apiProxyTarget = env.FOLLOW_API_PROXY_TARGET || 'http://localhost:5050'

  return {
    plugins: [vue()],
    resolve: {
      alias: {
        '@': fileURLToPath(new URL('./src', import.meta.url))
      }
    },
    server: {
      port: 3000,
      proxy: {
        '/api': {
          target: apiProxyTarget,
          changeOrigin: true
        },
        '/invite': {
          target: apiProxyTarget,
          changeOrigin: true
        },
        '/.well-known/follow': {
          target: apiProxyTarget,
          changeOrigin: true
        }
      }
    },
    build: {
      rolldownOptions: {
        output: {
          codeSplitting: {
            groups: [
              { name: 'vue-vendor', test: /\/node_modules\/(vue|@vue|vue-router|pinia)\//, priority: 3 },
              { name: 'http-vendor', test: /\/node_modules\/axios\//, priority: 2 },
              { name: 'element-plus', test: /\/node_modules\/@?element-plus\//, priority: 1 }
            ]
          }
        }
      }
    }
  }
})
