<template>
  <el-pagination
    v-model:current-page="currentPage"
    :page-size="pageSize"
    :page-sizes="pageSizes"
    :total="total"
    :pager-count="5"
    :disabled="disabled"
    :layout="compact ? 'prev, slot, next' : 'total, sizes, prev, pager, next'"
    class="admin-pagination"
    @current-change="emit('current-change', $event)"
    @update:page-size="handlePageSizeUpdate"
    @size-change="handleSizeChange"
  >
    <span class="compact-page" aria-live="polite">{{ currentPage }} / {{ Math.max(1, Math.ceil(total / pageSize)) }}</span>
  </el-pagination>
</template>

<script setup lang="ts">
import { ref, onMounted, onBeforeUnmount } from 'vue'

const query = window.matchMedia('(max-width: 479px)')
const compact = ref(query.matches)
function updateCompact(event: MediaQueryListEvent) { compact.value = event.matches }
onMounted(() => query.addEventListener('change', updateCompact))
onBeforeUnmount(() => query.removeEventListener('change', updateCompact))

const currentPage = defineModel<number>('currentPage', { required: true })

withDefaults(
  defineProps<{
    pageSize: number
    total: number
    pageSizes?: number[]
    disabled?: boolean
  }>(),
  {
    pageSizes: () => [10, 20, 50, 100],
    disabled: false
  }
)

const emit = defineEmits<{
  (event: 'current-change', page: number): void
  (event: 'update:pageSize', size: number): void
  (event: 'size-change', size: number): void
}>()

function handlePageSizeUpdate(size: number) {
  emit('update:pageSize', size)
}

function handleSizeChange(size: number) {
  emit('size-change', size)
}
</script>

<style scoped>
.compact-page {
  padding: 0 18px;
  color: var(--text-primary);
  font-variant-numeric: tabular-nums;
}

.admin-pagination {
  justify-content: flex-end;
  flex-wrap: wrap;
  gap: 8px 4px;
  padding: 16px 20px;
  border-top: 1px solid var(--border-subtle);
}

.admin-pagination :deep(.btn-prev),
.admin-pagination :deep(.btn-next),
.admin-pagination :deep(.el-pager li) {
  min-width: 44px;
  height: 44px;
  margin: 0 2px;
  color: var(--text-secondary) !important;
  line-height: 44px;
  background: var(--bg-pagination-btn) !important;
  border: 1px solid var(--border-subtle);
  border-radius: 8px;
}

.admin-pagination :deep(.btn-prev:hover:not(:disabled)),
.admin-pagination :deep(.btn-next:hover:not(:disabled)),
.admin-pagination :deep(.el-pager li:hover:not(.is-active)) {
  color: var(--text-primary) !important;
  background: var(--bg-surface-hover) !important;
}

.admin-pagination :deep(.el-pager li.is-active) {
  color: #ffffff !important;
  font-weight: 700;
  border-color: transparent;
  background: var(--primary-gradient) !important;
}

.admin-pagination :deep(.el-pagination__total) {
  margin-right: 12px;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}

.admin-pagination :deep(.el-pagination__sizes) {
  margin-right: 8px;
}

@media (max-width: 767px) {
  .admin-pagination {
    justify-content: center;
    padding: 12px 8px;
  }

  .admin-pagination :deep(.el-pagination__total),
  .admin-pagination :deep(.el-pagination__sizes) {
    display: none;
  }
}
</style>
