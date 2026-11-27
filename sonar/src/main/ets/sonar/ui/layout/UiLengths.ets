export function resolveVpLength(context: UIContext, value: Length): number {
  if (typeof value === 'number') {
    return Number.isFinite(value) ? value : 0;
  }
  if (typeof value !== 'string') {
    return 0;
  }
  const parsed: number = Number.parseFloat(value);
  if (!Number.isFinite(parsed)) {
    return 0;
  }
  return value.endsWith('px') ? context.px2vp(parsed) : parsed;
}
