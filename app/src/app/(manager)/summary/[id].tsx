import { Pressable, StyleSheet, View } from 'react-native';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { Card } from '../../../components/Card';
import { Screen } from '../../../components/Screen';
import { StateView } from '../../../components/StateView';
import { AppHeader } from '../../../components/AppHeader';
import { Text } from '../../../components/Text';
import { managerEmployeeReport, type RatingComment } from '../../../lib/manager';
import { formatKop } from '../../../lib/money';
import { useFocusQuery } from '../../../lib/useQuery';
import { colors, font, opacity, radius, space } from '../../../theme';
import { Icon } from '../../../components/Icon';

/** Детальный отчёт по сотруднику за период: деньги, работы, заявки, смены, оценки инициаторов. */
export default function EmployeeReportScreen() {
  const { id, from, to } = useLocalSearchParams<{ id: string; from: string; to: string }>();
  const employeeId = Number(id);
  const period = { from: String(from), to: String(to) };
  const router = useRouter();
  const q = useFocusQuery(() => managerEmployeeReport(employeeId, period), { key: `emp-report:${employeeId}:${period.from}:${period.to}` });
  const r = q.data;

  const perShiftSum = r ? Math.round(r.total_kop / Math.max(1, r.shifts)) : 0;
  const worksPerShift = r ? (r.entries / Math.max(1, r.shifts)).toFixed(1).replace('.', ',') : '0';

  return (
    <Screen header={<AppHeader title={r ? r.name : 'Сотрудник'} back />} status={q}>
      {r ? (
        <>
          <Card style={styles.total}>
            <View style={styles.sumLine}>
              <Text style={styles.totalLabel}>Выполнено работ</Text>
              <Text style={styles.totalSum}>{formatKop(r.total_kop)}</Text>
            </View>
            <Text style={styles.totalMeta}>
              работ: {r.entries} · заявок: {r.requests} · смен: {r.shifts} · в смену: {formatKop(perShiftSum)} · {worksPerShift} работ
            </Text>
            {r.rating_count > 0 && r.rating != null ? (
              <Text style={styles.ratingDark}>
                ★ {String(r.rating).replace('.', ',')} из 5 · {r.rating_count}{' '}
                {r.rating_count === 1 ? 'оценка' : r.rating_count < 5 ? 'оценки' : 'оценок'}
              </Text>
            ) : (
              <Text style={styles.ratingDark}>Оценок за период нет</Text>
            )}
          </Card>

          <Text style={styles.section}>Оценки инициаторов</Text>
          {r.comments.length === 0 ? <Text style={styles.meta}>Комментариев за период нет</Text> : null}
          {r.comments.map((c) => (
            <RatingRow key={c.request_id} c={c} />
          ))}
        </>
      ) : null}
    </Screen>
  );
}

function RatingRow({ c }: { c: RatingComment }) {
  const router = useRouter();
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={`Заявка № ${c.number}: оценка ${c.score} из 5`}
      onPress={() => router.push({ pathname: '/requests/[id]', params: { id: String(c.request_id), number: c.number } })}
      style={({ pressed }) => [styles.comment, pressed && { opacity: opacity.pressed }]}
    >
      <View style={styles.commentHead}>
        <Text style={styles.commentReq}>№ {c.number}</Text>
        <View style={styles.commentTail}>
          <Text style={styles.stars}>
            {'★'.repeat(c.score)}
            {'☆'.repeat(5 - c.score)}
          </Text>
          <Icon name="chevronRight" size={16} color={colors.muted} />
        </View>
      </View>
      {c.subject ? <Text style={styles.commentSubject} numberOfLines={2}>{c.subject}</Text> : null}
      {c.comment ? <Text style={styles.commentText}>«{c.comment}»</Text> : null}
      <Text style={styles.commentDate}>{c.rater ? `${c.rater} · ` : ''}{c.on_date.split('-').reverse().join('.')}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  total: { gap: space.s2, backgroundColor: colors.black, padding: space.s12 },
  sumLine: { flexDirection: 'row', alignItems: 'baseline', justifyContent: 'space-between', gap: space.s8 },
  totalLabel: { fontSize: font.small, color: colors.onDarkMuted },
  totalSum: { fontSize: font.sum, fontWeight: '800', color: colors.brand },
  totalMeta: { fontSize: font.small, color: colors.onDarkMuted },
  ratingDark: { fontSize: font.small, color: colors.white, fontWeight: '700', marginTop: space.s2 },
  section: { fontSize: font.small, fontWeight: '700', color: colors.muted, textTransform: 'uppercase', marginTop: space.s8 },
  meta: { fontSize: font.small, color: colors.muted },
  comment: { gap: space.s2, backgroundColor: colors.card, borderRadius: radius.card, padding: space.s16 },
  commentHead: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  commentTail: { flexDirection: 'row', alignItems: 'center', gap: space.s6 },
  commentReq: { fontSize: font.body, fontWeight: '700' },
  stars: { color: colors.brand, fontSize: font.body },
  commentSubject: { fontSize: font.small, color: colors.secondary },
  commentText: { fontSize: font.body },
  commentDate: { fontSize: font.caption, color: colors.muted },
});
