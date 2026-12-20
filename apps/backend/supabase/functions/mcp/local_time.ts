/// An instant as the runner's own wall clock reads it. Claude gets the UTC
/// instant too, but a date read off that puts an evening run on the next day.

export interface LocalDateTime {
  /// `yyyy-mm-dd`.
  date: string;
  /// `hh:mm`, 24-hour.
  time: string;
}

export function localDateTime(ms: number, timeZone: string): LocalDateTime {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    hourCycle: 'h23',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  }).formatToParts(new Date(ms));
  const get = (t: string) => parts.find((p) => p.type === t)?.value ?? '';
  return { date: `${get('year')}-${get('month')}-${get('day')}`, time: `${get('hour')}:${get('minute')}` };
}
