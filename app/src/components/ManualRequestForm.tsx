import { useState } from 'react';
import { StyleSheet, View } from 'react-native';
import { Text } from './Text';
import { humanError } from '../lib/errors';
import { useAuth } from '../lib/auth';
import { stripContacts } from '../lib/itsm';
import { attachCreatedPhotos, createManualRequest } from '../lib/requests';
import type { DraftPhoto } from '../lib/workPhotos';
import { PhotoPicker } from './PhotoPicker';
import { listMasters } from '../lib/shift';
import { useFocusQuery } from '../lib/useQuery';
import { colors, font, space } from '../theme';
import { BigButton } from './BigButton';
import { Card } from './Card';
import { Chip } from './Chip';
import { Field } from './Field';
import { MastersStatus } from './Masters';

/**
 * Новая заявка без номера ITSM: номер (1, 2, 3…) выдаёт сервер по порядку.
 * Мастер — заявка сразу «В работе» у него; руководитель — «Ожидает», можно сразу назначить мастеру.
 */
export function ManualRequestForm({ manager, onCreated }: { manager: boolean; onCreated: (r: { id: number; number: string; queued?: boolean }) => void }) {
  const { me } = useAuth();
  const mastersQ = useFocusQuery(() => (manager ? listMasters(me?.storeId) : Promise.resolve([])));
  const [title, setTitle] = useState('');
  const [details, setDetails] = useState('');
  const [assignee, setAssignee] = useState<number | null>(null);
  const [photos, setPhotos] = useState<DraftPhoto[]>([]);
  const [progress, setProgress] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  async function create() {
    setBusy(true);
    setErr(null);
    try {
      // телефоны и почты в тексте заявки не храним
      const r = await createManualRequest(stripContacts(title).trim(), stripContacts(details).trim() || null, assignee);
      await attachCreatedPhotos(r.id, r.number, photos, setProgress);
      onCreated(r);
    } catch (e) {
      setErr(humanError(e));
    } finally {
      setBusy(false);
      setProgress(null);
    }
  }

  return (
    <Card style={styles.card}>
      <Field label="Что нужно сделать" value={title} onChangeText={setTitle} placeholder="Например: заменить лампу в торговом зале" maxLength={200} />
      <Field
        label="Где, подробности (необязательно)"
        value={details}
        onChangeText={setDetails}
        multiline
        placeholder="Отдел, ряд, что сломано"
        maxLength={1000}
      />
      <Text style={styles.label}>Фото (необязательно)</Text>
      <PhotoPicker photos={photos} onChange={setPhotos} buttons />
      {manager ? (
        <>
          <Text style={styles.label}>Назначить сразу (необязательно)</Text>
          <MastersStatus q={mastersQ} />
          <View style={styles.chips}>
            <Chip label="Никому" selected={assignee == null} onPress={() => setAssignee(null)} />
            {(mastersQ.data ?? []).map((m) => (
              <Chip key={m.id} label={m.display_name} selected={assignee === m.id} onPress={() => setAssignee(m.id)} />
            ))}
          </View>
        </>
      ) : null}
      <Text style={styles.hint}>
        Номер заявки (№ 1, № 2…) присвоится автоматически, по порядку.{' '}
        {manager ? 'Заявка будет «Ожидает» — мастера увидят её в списке.' : 'Заявка сразу станет «В работе» у вас.'} Без имён и телефонов людей.
      </Text>
      {progress ? <Text style={styles.hint}>{progress}</Text> : null}
      {err ? <Text style={styles.err}>{err}</Text> : null}
      <BigButton title="Создать заявку" size="big" loading={busy} disabled={title.trim().length < 3} onPress={create} />
    </Card>
  );
}

const styles = StyleSheet.create({
  card: { gap: space.s10 },
  label: { fontSize: font.small, fontWeight: '700', color: colors.secondary },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: space.s6 },
  hint: { fontSize: font.caption, color: colors.muted },
  err: { color: colors.danger, fontSize: font.body },
});
