/** The in-app path to return to; anything that could leave the site falls back to the dashboard. */
export function safeRedirect(target: unknown): string {
  return typeof target === 'string' && target.startsWith('/') && !target.startsWith('//')
    ? target
    : '/'
}
