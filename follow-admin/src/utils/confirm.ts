export function isConfirmDismissed(error: unknown): boolean {
  return error === 'cancel' || error === 'close'
}
