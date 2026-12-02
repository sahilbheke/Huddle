import { useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useMemo, useState } from 'react';
import { Pressable, ScrollView, StyleSheet, View } from 'react-native';

import { ActivityCalendar, calendarStart, daySpan } from '@/components/activity-calendar';
import { Card, Screen, Section } from '@/components/screen';
import { ThemedText } from '@/components/themed-text';
import { Spacing } from '@/constants/theme';
import { useTheme } from '@/hooks/use-theme';
import { useAuth } from '@/lib/auth';
import { supabase } from '@/lib/supabase';

type BoardRow = {
  user_id: string;
  name: string;
  role: string;
  streak: number;
  best_streak: number;
  kept_pct: number;
  rest_used_week: number;
  done_today: boolean;
};
type GridRow = { user_id: string; name: string; day: string; status: string };
type RecordRow = {
  kind: string;
  type_label: string | null;
  record_kind: string | null;
  value: number;
  user_id: string;
  name: string;
};

/** The calendar shows this month and the two before it. */
const CALENDAR_MONTHS = 3;

/** A personal best shown as a readable value. */
function formatRecord(r: RecordRow): string {
  if (r.record_kind === 'fastest_5k') {
    const s = Math.round(r.value);
    return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')} for 5K`;
  }
  if (r.record_kind === 'top_score') return `${r.value} top score`;
  if (r.record_kind === 'biggest_deal') return `biggest deal ${r.value}`;
  return `${r.value}${r.type_label ? ` best ${r.type_label.toLowerCase()}` : ''}`;
}

export default function BoardScreen() {
  const theme = useTheme();
  const { session } = useAuth();
  const me = session?.user.id;
  const { id } = useLocalSearchParams<{ id: string }>();
  const [board, setBoard] = useState<BoardRow[]>([]);
  const [grid, setGrid] = useState<GridRow[]>([]);
  const [records, setRecords] = useState<RecordRow[]>([]);
  const [picked, setPicked] = useState<string | null>(null);

  const load = useCallback(async () => {
    // Enough days to fill the current month and the two before it.
    const now = new Date();
    const local = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
    const span = daySpan(calendarStart(local, CALENDAR_MONTHS), local) + 1;
    const [b, g, r] = await Promise.all([
      supabase.rpc('space_board', { p_space: id }),
      supabase.rpc('space_grid', { p_space: id, p_days: span }),
      supabase.rpc('space_records', { p_space: id }),
    ]);
    const rows = ((b.data as BoardRow[] | null) ?? []).sort(
      (a, z) => z.streak - a.streak || z.kept_pct - a.kept_pct || a.name.localeCompare(z.name),
    );
    setBoard(rows);
    setGrid((g.data as GridRow[] | null) ?? []);
    setRecords((r.data as RecordRow[] | null) ?? []);
  }, [id]);

  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  // Group the grid rows by member. The newest day the server sends is today
  // in the space's time zone.
  const { gridByUser, today } = useMemo(() => {
    const map = new Map<string, GridRow[]>();
    let latest = '';
    for (const row of grid) {
      const list = map.get(row.user_id) ?? [];
      list.push(row);
      map.set(row.user_id, list);
      if (row.day > latest) latest = row.day;
    }
    return { gridByUser: map, today: latest };
  }, [grid]);

  const selected =
    (picked && board.some((r) => r.user_id === picked) && picked) ||
    (board.some((r) => r.user_id === me) ? me : board[0]?.user_id);

  return (
    <Screen title="Board" subtitle="Ranked by current streak">
      <Section title="Standings">
        <Card>
          {board.length === 0 ? (
            <ThemedText type="small" themeColor="textSecondary">
              No activity yet. Log a check-in to start the board.
            </ThemedText>
          ) : (
            board.map((row, i) => (
              <View key={`${row.user_id}-${i}`} style={styles.row}>
                <ThemedText type="smallBold" style={styles.rank}>
                  {i + 1}
                </ThemedText>
                <View style={styles.grow}>
                  <ThemedText type="smallBold">
                    {row.name}
                    {row.user_id === me ? ' (you)' : ''}
                    {row.done_today ? ' ✅' : ''}
                  </ThemedText>
                  <ThemedText type="small" themeColor="textSecondary">
                    {row.kept_pct}% kept · best streak {row.best_streak}
                  </ThemedText>
                </View>
                <View style={styles.streak}>
                  <ThemedText type="smallBold" style={{ color: theme.accent, fontSize: 20 }}>
                    {row.streak}
                  </ThemedText>
                  <ThemedText type="small" themeColor="textSecondary">
                    day{row.streak === 1 ? '' : 's'}
                  </ThemedText>
                </View>
              </View>
            ))
          )}
        </Card>
      </Section>

      <Section title="Activity">
        {board.length > 1 ? (
          <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={styles.chips}>
            {board.map((row) => {
              const on = row.user_id === selected;
              return (
                <Pressable
                  key={row.user_id}
                  accessibilityRole="button"
                  accessibilityState={{ selected: on }}
                  onPress={() => setPicked(row.user_id)}
                  style={[
                    styles.chip,
                    { borderColor: on ? theme.text : theme.border, backgroundColor: on ? theme.text : theme.backgroundElement },
                  ]}>
                  <ThemedText type="smallBold" style={{ color: on ? theme.background : theme.text }} numberOfLines={1}>
                    {row.user_id === me ? 'You' : row.name.split(' ')[0]}
                  </ThemedText>
                </Pressable>
              );
            })}
          </ScrollView>
        ) : null}
        <Card>
          {selected && today ? (
            <ActivityCalendar days={gridByUser.get(selected) ?? []} today={today} months={CALENDAR_MONTHS} />
          ) : (
            <ThemedText type="small" themeColor="textSecondary">
              No activity yet.
            </ThemedText>
          )}
        </Card>
      </Section>

      <Section title="Personal bests">
        <Card>
          {records.length === 0 ? (
            <ThemedText type="small" themeColor="textSecondary">
              No records yet. They appear as people log their first runs, scores and deals.
            </ThemedText>
          ) : (
            records.map((r) => (
              <View key={r.kind} style={styles.row}>
                <ThemedText type="smallBold">🏆</ThemedText>
                <View style={styles.grow}>
                  <ThemedText type="smallBold">{formatRecord(r)}</ThemedText>
                  <ThemedText type="small" themeColor="textSecondary">
                    {r.name}
                    {r.user_id === me ? ' (you)' : ''}
                  </ThemedText>
                </View>
              </View>
            ))
          )}
        </Card>
      </Section>
    </Screen>
  );
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: Spacing.two, minHeight: 44 },
  rank: { width: 20, textAlign: 'center' },
  grow: { flex: 1 },
  streak: { alignItems: 'center', minWidth: 48 },
  chips: { gap: Spacing.two, paddingBottom: Spacing.two },
  chip: { minHeight: 36, paddingHorizontal: Spacing.three, borderRadius: 18, borderWidth: 1, justifyContent: 'center' },
});
