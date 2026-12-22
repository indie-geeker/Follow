(() => {
  const status = document.getElementById('status')
  const openButton = document.getElementById('open-follow')
  const tokenPattern = /^[A-Za-z0-9_-]{43}$/

  try {
    const secretFragment = window.location.hash.slice(1)
    window.history.replaceState(null, '', window.location.pathname)
    const fragment = new URLSearchParams(secretFragment)
    const keys = [...fragment.keys()]
    const servers = fragment.getAll('server')
    const tokens = fragment.getAll('token')
    if (
      keys.some(key => key !== 'server' && key !== 'token') ||
      servers.length !== 1 ||
      tokens.length !== 1 ||
      !tokenPattern.test(tokens[0])
    ) {
      throw new Error('invalid')
    }

    const server = new URL(servers[0])
    if (
      server.protocol !== 'https:' ||
      server.origin !== window.location.origin ||
      server.pathname !== '/' ||
      server.search ||
      server.hash ||
      server.username ||
      server.password
    ) {
      throw new Error('invalid')
    }

    const deepLink = new URL('follow://join')
    deepLink.searchParams.set('server', server.origin)
    deepLink.searchParams.set('token', tokens[0])
    openButton.href = deepLink.toString()
    openButton.hidden = false
    status.textContent = '邀请已就绪。Follow 会在你确认服务器后才检查邀请。'
  } catch {
    status.textContent = '邀请链接无效，请向家庭管理员索取新链接。'
  }
})()
