import { useLocalSearchParams, router } from 'expo-router';
import { requestLabel, myRequests } from '../../../lib/requests';
import { Fragment } from 'react';
import { StyleSheet } from 'react-native';
import { Text } from '../../../components/Text';
import { BigButton } from '../../../components/BigButton';
import { EntryCard } from '../../../components/EntryCard';
import { PhotoBadge } from '../../../components/PhotoStrip';
import { AppHeader } from '../../../components/AppHeader';
import { Screen } from '../../../components/Screen';
import { StateView } from '../../../components/StateView';
import { formatDate } from '../../../lib/dates';
import { formatQuantity, myEntries, statusLabel, type MyEntry } from '../../../lib/shift';
import { useFocusQuery } from '../../../lib/useQuery';
import { fetchEntryPhotos, type RemotePhoto } from '../../../lib/workPhotos';
import { colors, font, space } from '../../../theme';

const tone = { priced: 'ok', pending: 'wait', rejected: 'bad', awaiting: 'wait' } as const;

/**
 * Работы одной заявки за день (из «Истории»): список работ с фото,
 * отклонённую можно исправить и отправить снова.
 */
export default function HistoryRequestScreen() {
  const { date, num } = useLocalSearchParams<{ date?: string; num?: string }>();
  const day = date ?? '';
  const reqNum = num ?? '';

  const query = useFocusQuery(
    async () => {
      const all = await myEntries(60);
      const rows = all.filter((r) => r.work_date === day && (reqNum ? r.request_number === reqNum : !r.request_number));
      // UX-18: сбой загрузки фото не должен выглядеть как «фото нет» — отмечаем отдельным флагом.
      let photosFailed = false;
      const photos = await fetchEntryPhotos(rows.map((r) => r.entry_id)).catch(() => {
        photosFailed = true;
        return {} as Record<number, RemotePhoto[]>;
      });
      return { rows, photos, photosFailed };
    },
    { key: `history:req:${day}:${reqNum}`, persist: false },
  );
  const { data, error, loading, reload } = query;
  // исправить отклонённую работу можно только в своей заявке «В работе»
  const mineQ = useFocusQuery(myRequests, { key: 'home:mine' });
  const activeNumbers = new Set((mineQ.data ?? []).filter((m) => m.status === 'in_work' && m.responsible).map((m) => m.number));

  return (
    <Screen
      status={query}
      header={
        <AppHeader
          title={reqNum ? `Заявка ${requestLabel(reqNum)}` : 'Работы без заявки'}
          subtitle={day ? formatDate(day) : undefined}
          back
        />
      }
    >
      {!data ? <StateView loading={loading} error={error} onRetry={reload} /> : null}
      {data && !data.rows.length ? <Text style={styles.empty}>Работ не найдено.</Text> : null}
      {data && data.photosFailed && data.rows.length ? <Text style={styles.note}>Значки «есть фото» не загрузились — откройте экран ещё раз.</Text> : null}
      {data?.rows.map((r: MyEntry) => (
        <Fragment key={r.entry_id}>
          <EntryCard
            name={r.name}
            category={`${r.is_custom ? 'Вне прайса' : r.category ?? ''}`}
            isCustom={false}
            quantity={formatQuantity(r.quantity)}
            unitCode={r.unit_code}
            department={r.department_name}
            performers={r.performer_names}
            note={r.note}
            status={{ label: statusLabel[r.status], tone: tone[r.status] }}
            comment={r.status === 'rejected' ? r.reject_comment : null}
            extra={<PhotoBadge photos={data?.photos[r.entry_id]} />}
          />
          {r.status === 'rejected' && r.client_uuid ? (
            r.request_number && activeNumbers.has(r.request_number) ? (
              <BigButton title="Исправить и отправить снова" onPress={() => router.push({ pathname: '/fix', params: { id: String(r.entry_id) } })} />
            ) : (
              <Text style={styles.note}>Заявка уже не у вас в работе — исправить эту работу может МВСО.</Text>
            )
          ) : null}
        </Fragment>
      ))}
    </Screen>
  );
}

const styles = StyleSheet.create({
  note: { fontSize: font.small, color: colors.secondary },
  empty: { color: colors.muted, fontSize: font.body, textAlign: 'center' },
});
