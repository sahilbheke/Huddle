import { useState } from 'react';
import { type LayoutChangeEvent, StyleSheet, View } from 'react-native';

import { ThemedText } from '@/components/themed-text';
import { Spacing } from '@/constants/theme';
import { useTheme } from '@/hooks/use-theme';

/** One day of one member, as `space_grid` returns it. */
export type CalendarDay = { day: string; status: string };

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const MONTH_NAMES = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];
const PER_ROW = 14;
const GAP = 7;
const LABEL_WIDTH = 44;

const pad = (n: number) => String(n).padStart(2, '0');
const daysInMonth = (y: number, m: number) => new Date(Date.UTC(y, m + 1, 0)).getUTCDate();

/** The first day of the window the calendar shows: the 1st of the month `months - 1` before `today`. */
export function calendarStart(today: string, months: number): string {
  const [y, m] = today.split('-').map(Number);
  const d = new Date(Date.UTC(y, m - 1 - (months - 1), 1));
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-01`;
}

/** Whole days from `from` to `to` (both YYYY-MM-DD), inclusive. */
export function daySpan(from: string, to: string): number {
  return Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000) + 1;
}

type Props = {
  /** The member's days; any order, duplicates are fine. */
  days: CalendarDay[];
  /** Today in the space's time zone, YYYY-MM-DD. */
  today: string;
  /** How many months to show, ending with the current one. */
  months?: number;
};

/**
 * A month-by-month dot calendar: one dot per day, filled for done, soft for
 * rest, grey for missed, hollow for days still to come. The big number on
 * top counts the done days in the current month.
 */
export function ActivityCalendar({ days, today, months = 3 }: Props) {
  const theme = useTheme();
  const [width, setWidth] = useState(0);

  const byDay = new Map<string, string>();
  for (const d of days) {
    const prev = byDay.get(d.day);
    if (!prev || prev === 'none' || prev === 'today') byDay.set(d.day, d.status);
  }

  const [ty, tm] = today.split('-').map(Number);
  const monthList: { y: number; m: number }[] = [];
  for (let i = months - 1; i >= 0; i--) {
    const d = new Date(Date.UTC(ty, tm - 1 - i, 1));
    monthList.push({ y: d.getUTCFullYear(), m: d.getUTCMonth() });
  }

  const thisMonth = `${ty}-${pad(tm)}-`;
  let done = 0;
  let rest = 0;
  let missed = 0;
  for (const [day, status] of byDay) {
    if (!day.startsWith(thisMonth)) continue;
    if (status === 'done') done++;
    else if (status === 'rest') rest++;
    else if (status === 'missed') missed++;
  }

  // Fit 14 dots per row into whatever width the card gives us.
  const dotsWidth = Math.max(0, width - LABEL_WIDTH - Spacing.two);
  const size = width ? Math.min(14, Math.max(8, Math.floor((dotsWidth - GAP * (PER_ROW - 1)) / PER_ROW))) : 12;
  const gap = width ? Math.max(4, Math.floor((dotsWidth - size * PER_ROW) / (PER_ROW - 1))) : GAP;

  const missedColour = theme.textSecondary;
  const dotStyle = (status: string, future: boolean, isToday: boolean) => {
    const base = { width: size, height: size, borderRadius: size / 2 };
    if (future) return [base, { borderWidth: 1.5, borderColor: theme.textSecondary, opacity: 0.45 }];
    switch (status) {
      case 'done':
        return [base, { backgroundColor: theme.accent }];
      case 'rest':
        return [base, { backgroundColor: theme.accent, opacity: 0.32 }];
      case 'missed':
        return [base, { backgroundColor: missedColour, opacity: 0.55 }];
      default:
        // Today before logging, or a day before the member joined.
        return [
          base,
          isToday
            ? { borderWidth: 2, borderColor: theme.accent }
            : { backgroundColor: theme.textSecondary, opacity: 0.18 },
        ];
    }
  };

  return (
    <View onLayout={(e: LayoutChangeEvent) => setWidth(e.nativeEvent.layout.width)} style={styles.wrap}>
      <View>
        <ThemedText type="smallBold" themeColor="textSecondary" style={styles.kicker}>
          ACTIVE DAYS IN {MONTH_NAMES[tm - 1].toUpperCase()}
        </ThemedText>
        <View style={styles.bigRow}>
          <ThemedText style={[styles.big, { color: theme.text }]}>{done}</ThemedText>
          <ThemedText type="default" themeColor="textSecondary">
            day{done === 1 ? '' : 's'}
          </ThemedText>
        </View>
        <ThemedText type="small" themeColor="textSecondary">
          {rest} rest · {missed} missed
        </ThemedText>
      </View>

      <View style={styles.months}>
        {monthList.map(({ y, m }) => {
          const n = daysInMonth(y, m);
          const current = y === ty && m === tm - 1;
          return (
            <View key={`${y}-${m}`} style={styles.month}>
              <ThemedText
                type="smallBold"
                themeColor={current ? 'text' : 'textSecondary'}
                style={[styles.monthLabel, { lineHeight: size + 2 }]}>
                {MONTHS[m].toUpperCase()}
              </ThemedText>
              <View style={[styles.dots, { gap, width: dotsWidth || undefined }]}>
                {Array.from({ length: n }, (_, i) => {
                  const day = `${y}-${pad(m + 1)}-${pad(i + 1)}`;
                  const status = byDay.get(day) ?? 'none';
                  const future = day > today;
                  const isToday = day === today;
                  return (
                    <View
                      key={day}
                      style={dotStyle(status, future, isToday)}
                      accessibilityLabel={`${MONTHS[m]} ${i + 1}: ${future ? 'upcoming' : status === 'today' ? 'not logged yet' : status}`}
                    />
                  );
                })}
              </View>
            </View>
          );
        })}
      </View>

      <View style={styles.legend}>
        {(
          [
            ['Done', { backgroundColor: theme.accent }],
            ['Rest', { backgroundColor: theme.accent, opacity: 0.32 }],
            ['Missed', { backgroundColor: missedColour, opacity: 0.55 }],
            ['Upcoming', { borderWidth: 1.5, borderColor: theme.textSecondary, opacity: 0.45 }],
          ] as const
        ).map(([label, s]) => (
          <View key={label} style={styles.legendItem}>
            <View style={[styles.legendDot, s]} />
            <ThemedText type="small" themeColor="textSecondary">
              {label}
            </ThemedText>
          </View>
        ))}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { gap: Spacing.four },
  kicker: { letterSpacing: 1, fontSize: 12 },
  bigRow: { flexDirection: 'row', alignItems: 'baseline', gap: Spacing.two },
  big: { fontSize: 56, lineHeight: 62, fontWeight: 800, letterSpacing: -1 },
  months: { gap: Spacing.four },
  month: { flexDirection: 'row', gap: Spacing.two, alignItems: 'flex-start' },
  monthLabel: { width: LABEL_WIDTH, fontSize: 13, letterSpacing: 0.5 },
  dots: { flexDirection: 'row', flexWrap: 'wrap', rowGap: 10 },
  legend: { flexDirection: 'row', flexWrap: 'wrap', gap: Spacing.three },
  legendItem: { flexDirection: 'row', alignItems: 'center', gap: Spacing.one },
  legendDot: { width: 10, height: 10, borderRadius: 5 },
});
