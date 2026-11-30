<template>
  <el-config-provider :locale="zhCn"><router-view /></el-config-provider>
</template>

<script setup lang="ts">
import { ElConfigProvider } from 'element-plus'
import zhCn from 'element-plus/es/locale/lang/zh-cn'
</script>

<style>
* {
  margin: 0;
  padding: 0;
  box-sizing: border-box;
}

body {
  font-family: 'Avenir Next', 'SF Pro Display', 'Segoe UI', 'PingFang SC',
    'Microsoft YaHei', sans-serif;
}
</style>
