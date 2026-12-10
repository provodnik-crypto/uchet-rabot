import { router } from 'expo-router';
import { StyleSheet, Pressable, View } from 'react-native';
import { requestLabel } from '../../lib/requests';
import { Text } from '../../components/Text';
import { AppHeader } from '../../components/AppHeader';
import { BottomTabs } from '../../components/BottomTabs';
import { Screen } from '../../components/Screen';
import { StateView } from '../../components/StateView';
import { formatDate } from '../../lib/dates';
import { myEntries, type MyEntry } from '../../lib/shift';
import { useFocusQuery } from '../../lib/useQuery';
import { colors, font, radius, size, space } from '../../theme';

type ReqGroup = { date: string; num: string | null; rows: MyEntry[] };

const pluralWorks = (n: number) => (n % 10 === 1 && n % 100 !== 11 ? 'работа' : [2, 3, 4].includes(n % 10) && ![12, 13, 14].includes(n % 100) ? 'работы' : 'работ');

/** Сводный статус заявки по её работам. */
function summary(rows: MyEntry[]): { label: string; tone: 'ok' | 'wait' | 'bad' } {
  const st = rows.map((r) => r.status);
  if (st.includes('rejected')) return { label: 'Есть отклонённые', tone: 'bad' };
  if (st.includes('pending')) return { label: 'На оценке', tone: 'wait' };
  if (st.includes('awaiting')) return { label: 'Ждёт приёмки', tone: 'wait' };
  return { label: 'Принято', tone: 'ok' };
}

export default function HistoryScreen() {
  const query = useFocusQuery(() => myEntries(60), { key: 'history', persist: false });
  const { data, error, loading, reload } = query;

  // День -> заявки этого дня (работы без заявки — отдельная группа «Без заявки»).
  const groups: ReqGroup[] = [];
  for (const r of data ?? []) {
    const g = groups.find((x) => x.date === r.work_date && x.num === r.request_number);
    if (g) g.rows.push(r);
    else groups.push({ date: r.work_date, num: r.request_number, rows: [r] });
  }
  // Порядок дней — как пришли строки (свежие сверху); внутри дня заявки в порядке работ.
  const days: { date: string; groups: ReqGroup[] }[] = [];
  for (const g of groups) {
    const d = days.find((x) => x.date === g.date);
    if (d) d.groups.push(g);
    else days.push({ date: g.date, groups: [g] });
  }

  const open = (date: string, num: string | null) =>
    router.push({ pathname: '/history/request', params: { date, num: num ?? '' } });

  return (
    <Screen status={query} tabs footer={<BottomTabs />} header={<AppHeader title="История" large />}>
      {!data ? <StateView loading={loading} error={error} onRetry={reload} /> : null}
      {data && !data.length ? <Text style={styles.empty}>За последние 60 дней работ нет.</Text> : null}
      {days.map((d) => (
        <View key={d.date} style={styles.day}>
          <Text style={styles.date}>{formatDate(d.date)}</Text>
          {d.groups.map((g) => {
            const st = summary(g.rows);
            return (
              <Pressable
                key={`${g.date}:${g.num ?? 'none'}`}
                accessibilityRole="button"
                onPress={() => open(g.date, g.num)}
                style={({ pressed }) => [styles.card, pressed && styles.pressed]}
              >
                <View style={styles.row}>
                  <Text style={styles.name} numberOfLines={2}>
                    {g.num ? `Заявка ${requestLabel(g.num)}` : 'Без заявки'}
                  </Text>
                  <View style={[styles.pill, st.tone === 'ok' && styles.pillOk, st.tone === 'wait' && styles.pillWait, st.tone === 'bad' && styles.pillBad]}>
                    <Text style={styles.pillText}>{st.label}</Text>
                  </View>
                </View>
                <Text style={styles.meta}>
                  {[g.rows[0].department_name, `${g.rows.length} ${pluralWorks(g.rows.length)}`].filter(Boolean).join(' · ')}
                </Text>
              </Pressable>
            );
          })}
        </View>
      ))}
    </Screen>
  );
}

const styles = StyleSheet.create({
  day: { gap: space.s10 },
  date: { fontSize: font.title, fontWeight: '800', marginTop: space.s8 },
  card: { backgroundColor: colors.card, borderRadius: radius.card, padding: space.s16, gap: space.s6 },
  pressed: { opacity: 0.8 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: space.s10 },
  name: { flex: 1, fontSize: font.lead, fontWeight: '700' },
  meta: { fontSize: font.small, color: colors.secondary },
  pill: { height: size.tag, paddingHorizontal: space.s8, borderRadius: radius.small, alignItems: 'center', justifyContent: 'center' },
  pillOk: { backgroundColor: colors.successBg },
  pillWait: { backgroundColor: colors.note },
  pillBad: { backgroundColor: colors.dangerBg },
  pillText: { fontSize: font.caption, fontWeight: '600', color: colors.text },
  empty: { color: colors.muted, fontSize: font.body, textAlign: 'center' },
});
