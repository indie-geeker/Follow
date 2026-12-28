import { createRouter, createWebHistory } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { useCapabilitiesStore } from '@/stores/capabilities'
import { safeRedirect } from '@/utils/redirect'

const router = createRouter({
  history: createWebHistory(),
  routes: [
    {
      path: '/login',
      name: 'Login',
      component: () => import('@/views/auth/LoginView.vue'),
      meta: { requiresAuth: false, title: '登录' }
    },
    {
      path: '/unavailable',
      name: 'ServerUnavailable',
      component: () => import('@/views/ServerUnavailableView.vue'),
      meta: { requiresAuth: false, title: '无法连接服务器' }
    },
    {
      path: '/',
      component: () => import('@/layouts/AdminLayout.vue'),
      meta: { requiresAuth: true },
      children: [
        {
          path: '',
          name: 'Dashboard',
          component: () => import('@/views/dashboard/DashboardView.vue'),
          meta: { title: '仪表盘' }
        },
        {
          path: 'tracks',
          name: 'Tracks',
          component: () => import('@/views/music/TracksView.vue'),
          meta: { title: '曲目管理' }
        },
        {
          path: 'tracks/library-sync',
          name: 'LibrarySync',
          component: () => import('@/views/music/LibrarySyncView.vue'),
          meta: { title: '曲库同步' }
        },
        {
          path: 'tracks/imports',
          name: 'MusicImports',
          component: () => import('@/views/music/imports/MusicImportListView.vue'),
          meta: { activeMenu: '/tracks/imports', title: '音乐导入任务' }
        },
        {
          path: 'tracks/imports/new',
          name: 'MusicImportCreate',
          component: () => import('@/views/music/imports/MusicImportCreateView.vue'),
          meta: { activeMenu: '/tracks/imports', title: '创建导入任务' }
        },
        {
          path: 'tracks/imports/:jobId',
          name: 'MusicImportDetail',
          component: () => import('@/views/music/imports/MusicImportDetailView.vue'),
          meta: { activeMenu: '/tracks/imports', title: '导入任务详情' }
        },
        {
          path: 'tracks/imports/folder-upload/:uploadId?',
          name: 'MusicImportFolderUpload',
          component: () => import('@/views/music/imports/MusicImportFolderUploadView.vue'),
          meta: { activeMenu: '/tracks/imports', title: '上传音乐文件夹' }
        },
        {
          path: 'tracks/imports/:jobId/review',
          name: 'MusicImportReview',
          component: () => import('@/views/music/imports/MusicImportReviewView.vue'),
          meta: { activeMenu: '/tracks/imports', title: '重复曲目人工复核' }
        },
        {
          path: 'artists',
          name: 'Artists',
          component: () => import('@/views/music/ArtistsView.vue'),
          meta: { title: '艺术家' }
        },
        {
          path: 'albums',
          name: 'Albums',
          component: () => import('@/views/music/AlbumsView.vue'),
          meta: { title: '专辑' }
        },
        {
          path: 'tags',
          name: 'Tags',
          component: () => import('@/views/music/TagsView.vue'),
          meta: { title: '标签管理' }
        },
        {
          path: 'audio-cache',
          name: 'AudioCache',
          component: () => import('@/views/music/AudioCacheView.vue'),
          meta: { title: '音频缓存' }
        },
        {
          path: 'users',
          name: 'Users',
          component: () => import('@/views/users/UsersView.vue'),
          meta: { title: '用户管理' }
        },
        {
          path: ':pathMatch(.*)*',
          name: 'NotFound',
          component: () => import('@/views/NotFoundView.vue'),
          meta: { title: '页面未找到' }
        }
      ]
    }
  ]
})

router.beforeEach(async (to) => {
  const authStore = useAuthStore()

  if (!authStore.isRestored && !authStore.restoreError) {
    await authStore.restoreSession()
  }

  if (!authStore.isRestored && to.meta.requiresAuth) {
    return { name: 'ServerUnavailable', query: { redirect: to.fullPath } }
  }
  if (authStore.isRestored && to.name === 'ServerUnavailable') {
    return safeRedirect(to.query.redirect)
  }

  if (to.meta.requiresAuth && !authStore.isAuthenticated) {
    return {
      path: '/login',
      query: { redirect: to.fullPath }
    }
  }

  const capabilities = useCapabilitiesStore()
  if (to.meta.requiresAuth) {
    await capabilities.load()
    if (!authStore.isAuthenticated) {
      return {
        path: '/login',
        query: { redirect: to.fullPath }
      }
    }
    const isImport = to.meta.activeMenu === '/tracks/imports'
    if (!capabilities.loaded && (isImport || to.name === 'LibrarySync')) return { name: 'Dashboard' }
    if (capabilities.direct && isImport) return { name: 'LibrarySync' }
    if (!capabilities.direct && to.name === 'LibrarySync') return { name: 'Tracks' }
  } else if (!authStore.isAuthenticated) {
    capabilities.reset()
  }

  if (to.path === '/login' && authStore.isAuthenticated) {
    return '/'
  }

  return true
})

router.afterEach((to) => {
  const title = typeof to.meta.title === 'string' ? to.meta.title : ''
  document.title = title ? `${title} - Follow Admin` : 'Follow Admin'
})

export default router
