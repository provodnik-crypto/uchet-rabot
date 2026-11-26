import { useEffect, useState } from 'react';
import { Keyboard, Image, Pressable, StyleSheet, View } from 'react-native';
import { router } from 'expo-router';
import { openDialog } from '../../../components/AppDialog';
import { AppHeader } from '../../../components/AppHeader';
import { BigButton } from '../../../components/BigButton';
import { Chip } from '../../../components/Chip';
import { Field } from '../../../components/Field';
import { PhotoPicker } from '../../../components/PhotoPicker';
import { Screen } from '../../../components/Screen';
import { SelectField } from '../../../components/SelectField';
import { Text } from '../../../components/Text';
import { humanError } from '../../../lib/errors';
import { ScrollIntoView } from '../../../components/ScrollIntoView';
import {
  addDepartmentByName,
  createInitiatorRequest,
  initiatorProfile,
  WORK_CATEGORIES,
  type InitiatorProfileInfo,
} from '../../../lib/initiators';
import { cleanDepartmentName, listDepartments } from '../../../lib/departments';
import { useFocusQuery } from '../../../lib/useQuery';
import {
  uploadPhotos,
  forgetLocalPhotos,
  toPayload,
  pickFile,
  uploadFiles,
  forgetLocalFiles,
  toFilesPayload,
  MAX_FILES,
  type DraftPhoto,
  type DraftFile,
} from '../../../lib/workPhotos';
import { colors, font, lineHeight, radius, space, stroke } from '../../../theme';

/** Экран «Новая заявка»: тот же состав сведений, что в бумажном шаблоне, но коротко и с фото. */
export default function NewInitiatorRequestScreen() {
  const deptQ = useFocusQuery(listDepartments, { key: 'init:departments' });
  const [category, setCategory] = useState<string | null>(null);
  const [description, setDescription] = useState('');
  const [deptId, setDeptId] = useState<number | null>(null);
  const [place, setPlace] = useState('');
  const [photos, setPhotos] = useState<DraftPhoto[]>([]);
const [files, setFiles] = useState<DraftFile[]>([]);
  const [urgent, setUrgent] = useState(false);
  const [materials, setMaterials] = useState('');
  const [newDept, setNewDept] = useState('');
  const [addingDept, setAddingDept] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState('');
  // профиль подставляет отдел из учётки: в форме поле «Отдел» не показываем — не дублируем
  const [profile, setProfile] = useState<InitiatorProfileInfo | null>(null);
  const [profileReady, setProfileReady] = useState(false);
  // шаг «Проверка»: инициатор смотрит оформленную заявку и подтверждает отправку
  const [step, setStep] = useState<'form' | 'review'>('form');

  // Отдел из учётки — подставляем сразу (руководитель задал при регистрации).
  useEffect(() => {
    let on = true;
    initiatorProfile()
      .then((p) => {
        if (!on) return;
        setProfile(p);
        if (p?.department_id) setDeptId((cur) => cur ?? p.department_id ?? null);
      })
      .catch(() => {})
      .finally(() => {
        if (on) setProfileReady(true);
      });
    return () => {
      on = false;
    };
  }, []);

  const departments = deptQ.data ?? [];
  // поле «Отдел» появляется, только если в профиле отдел не выбран
  const needDeptPick = profileReady && !deptId;
  // телефон обязателен (26.11): мобильный из профиля или рабочий от МВСО
  const noPhone = profileReady && !!profile && !profile.mobile && !profile.work_phone;
  const deptOptions = departments.filter((d) => d.is_active).map((d) => ({ value: d.id, label: d.name }));
  const deptName =
    departments.find((d) => d.id === deptId)?.name ??
    (profile?.department_id === deptId ? (profile?.department_name ?? null) : null);

  async function addDepartment() {
    const name = cleanDepartmentName(newDept);
    if (!name) return setError('Напишите название отдела');
    setError(null);
    setAddingDept(true);
    try {
      const id = await addDepartmentByName(name);
      await deptQ.reload();
      setDeptId(id);
      setNewDept('');
      setAddingDept(false);
    } catch (e) {
      setError(humanError(e));
      setAddingDept(false);
    }
  }

  function validate(): string | null {
    if (noPhone) return 'Сначала укажите свой мобильный в профиле — мастер должен уметь вам позвонить';
    if (!category) return 'Выберите категорию заявки';
    if (description.trim().length < 3) return 'Опишите задачу';
    if (description.trim().length > 200) return 'Описание: до 200 знаков';
    if (!deptId) return 'Отдел не задан в профиле — выберите свой отдел перед созданием заявки';
    if (!place.trim()) return 'Укажите место проведения работ: аллея, подиум, бокс';
    if (photos.filter((p) => p.path || p.localUri).length < 1) return 'Добавьте минимум одно фото — без него заявку не принять';
    return null;
  }

  /** «Отправить» — проверяем поля и показываем оформленную заявку на проверку. */
  function toReview() {
    const problem = validate();
    if (problem) return setError(problem);
    setError(null);
    // клавиатура не должна мешать экрану проверки и диалогу отправки (жалоба 23.11)
    Keyboard.dismiss();
    setStep('review');
  }

  /** «Подтверждаю» — настоящая отправка: фото в хранилище, заявка в базу. */
  async function confirm() {
    setError(null);
    setBusy(true);
    try {
      // Результат загрузки собираем в свою карту: массив `photos` в замыкании устаревает после setPhotos.
      const uploaded = new Map<string, DraftPhoto>();
      if (photos.some((p) => !p.path)) {
        setProgress('Загружаю фото…');
        try {
          await uploadPhotos(
            photos,
            (p) => {
              uploaded.set(p.key, p);
              setPhotos((prev) => prev.map((x) => (x.key === p.key ? p : x)));
            },
            (done, total) => setProgress(`Загружаю фото… ${done} из ${total}`),
          );
        } catch {
          setBusy(false);
          setProgress('');
          setError('Не удалось загрузить фото — проверьте интернет и нажмите «Подтверждаю» ещё раз');
          return;
        }
      }
      // файлы-вложения (необязательные) — в тот же бакет, после фото
      if (files.some((f) => !f.path)) {
        setProgress('Загружаю файлы…');
        try {
          await uploadFiles(
            files,
            (f) => setFiles((prev) => prev.map((x) => (x.key === f.key ? f : x))),
            (done, total) => setProgress(`Загружаю файлы… ${done} из ${total}`),
          );
        } catch {
          setBusy(false);
          setProgress('');
          setError('Не удалось загрузить файл — проверьте интернет и нажмите «Подтверждаю» ещё раз');
          return;
        }
      }
      setProgress('Отправляю заявку…');
      const res = await createInitiatorRequest({
        category: category!,
        description: description.trim(),
        departmentId: deptId!,
        place: place.trim(),
        due: null,
        urgent: urgent,
        safety: urgent,
        materials: materials.trim() || null,
        photos: toPayload(photos.map((p) => uploaded.get(p.key) ?? p)),
        files: toFilesPayload(files),
      });
      forgetLocalPhotos(photos);
      forgetLocalFiles(files);
      setBusy(false);
      setProgress('');
      await openDialog({
        title: 'Готово',
        message: `Заявка № ${res.number} отправлена МВСО.`,
        buttons: [{ text: 'Отлично', onPress: () => router.replace('/') }],
      });
    } catch (e) {
      setError(humanError(e));
      setBusy(false);
      setProgress('');
    }
  }

  if (step === 'review') {
    return (
      <Screen
        header={<AppHeader title="Проверьте заявку" back={() => setStep('form')} />}
        footer={
          <View style={styles.reviewButtons}>
            <BigButton title={progress || 'Подтверждаю'} onPress={confirm} loading={busy} disabled={busy} />
            <BigButton title="Изменить" variant="secondary" onPress={() => setStep('form')} disabled={busy} />
          </View>
        }
      >
        <Text style={styles.hint}>
          Проверьте всё, что написали. «Подтверждаю» — отправить заявку, «Изменить» — вернуться и поправить.
        </Text>

        <ReviewRow label="Категория заявки" value={category ?? ''} />
        <ReviewRow label="Опишите задачу" value={description} />
        <ReviewRow label="Место проведения работ" value={place} />

        <View style={styles.reviewPhotos}>
          <Text style={styles.reviewLabel}>Фото</Text>
          <View style={styles.thumbs}>
            {photos.map((p) => {
              const uri = p.thumbUri ?? p.localUri;
              return uri ? <Image key={p.key} source={{ uri }} style={styles.thumb} /> : null;
            })}
          </View>
        </View>

        {files.length ? (
          <View style={styles.reviewPhotos}>
            <Text style={styles.reviewLabel}>Файлы</Text>
            {files.map((f) => (
              <Text key={f.key} style={styles.reviewFile}>
                📎 {f.name}
              </Text>
            ))}
          </View>
        ) : null}

        {urgent ? (
          <ReviewRow label="Заявка по безопасности" value="Да — требует реакции МВСО" />
        ) : (
          <ReviewRow label="Срок" value="Назначит МВСО" />
        )}
        {materials.trim() ? <ReviewRow label="Материалы" value={materials} /> : null}
        {deptName ? <ReviewRow label="Отдел" value={deptName} /> : null}

        {error ? (
          <ScrollIntoView>
            <Text style={styles.error}>{error}</Text>
          </ScrollIntoView>
        ) : null}
      </Screen>
    );
  }

  return (
    <Screen
      header={<AppHeader title="Новая заявка" back />}
      footer={<BigButton title="Отправить" onPress={toReview} />}
    >
      <Text style={styles.hint}>Поля со звёздочкой — обязательные. Фото помогает мастеру понять задачу.</Text>

      {noPhone ? (
        <View style={styles.phoneWarn}>
          <Text style={styles.phoneWarnText}>
            Укажите свой мобильный в профиле — без телефона заявку создать нельзя. Номер видит только МВСО.
          </Text>
          <Text style={styles.link} onPress={() => router.push('/profile')}>
            Открыть профиль
          </Text>
        </View>
      ) : null}

      <Text style={styles.label}>Категория заявки *</Text>
      <View style={styles.chips}>
        {WORK_CATEGORIES.map((c) => (
          <Chip key={c} label={c} selected={category === c} onPress={() => setCategory(c)} />
        ))}
      </View>

      <Field
        label="Опишите задачу *"
        value={description}
        onChangeText={setDescription}
        multiline
        maxLength={200}
        placeholder="Например: собрать шкаф распашной, зеркало 240×238, 6 дверей, ЛДСП дуб комано, ЛМ 89433656"
        hint="Артикул, количество и цвет пишите прямо сюда — до 200 знаков"
        style={styles.tallInput}
      />

      {needDeptPick ? (
        <View style={styles.newDept}>
          <SelectField
            label="Отдел *"
            value={deptId}
            options={deptOptions}
            onChange={setDeptId}
            placeholder="Выберите отдел"
            error={deptQ.error ? 'Не удалось загрузить отделы' : null}
          />
          {addingDept || deptOptions.length === 0 ? (
            <View style={styles.newDept}>
              <Field label="Новый отдел" value={newDept} onChangeText={setNewDept} placeholder="Например, Аллея 3 — освещение" />
              <BigButton title="Добавить отдел" size="small" variant="secondary" onPress={addDepartment} loading={addingDept} />
            </View>
          ) : (
            <Text style={styles.link} onPress={() => setAddingDept(true)}>
              Нет отдела в списке? Добавить
            </Text>
          )}
        </View>
      ) : null}

      <Field
        label="Место проведения работ *"
        value={place}
        onChangeText={setPlace}
        multiline
        maxLength={200}
        placeholder="Центральный подиум, третий бокс справа"
        style={styles.wideInput}
      />

      <View>
        <Text style={styles.label}>Фото *</Text>
        <PhotoPicker photos={photos} onChange={setPhotos} required caption="Добавьте минимум одно фото" />
      </View>

      <View>
        <Text style={styles.label}>Файлы (необязательно)</Text>
        {files.map((f) => (
          <View key={f.key} style={styles.fileRow}>
            <Text style={styles.fileName} numberOfLines={1}>
              📎 {f.name}
            </Text>
            <Pressable
              accessibilityRole="button"
              accessibilityLabel={`Удалить файл ${f.name}`}
              hitSlop={8}
              onPress={() => setFiles((prev) => prev.filter((x) => x.key !== f.key))}
            >
              <Text style={styles.fileRemove}>Удалить</Text>
            </Pressable>
          </View>
        ))}
        {files.length < MAX_FILES ? (
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="Приложить файл"
            style={({ pressed }) => [styles.fileAdd, pressed && { opacity: 0.7 }]}
            onPress={async () => {
              const f = await pickFile();
              if (f) setFiles((prev) => (prev.some((x) => x.key === f.key) ? prev : [...prev, f]));
            }}
          >
            <Text style={styles.fileAddText}>📎 Приложить файл (PDF, Word, Excel…)</Text>
          </Pressable>
        ) : null}
        <Text style={styles.fileHint}>Например, проектную документацию. Не обязательно.</Text>
      </View>

      <View>
        <Chip
          label="Срочно. Заявка связана с безопасностью"
          selected={urgent}
          danger
          onPress={() => setUrgent((u) => !u)}
        />
      </View>

      <Field
        label="Материалы"
        value={materials}
        onChangeText={setMaterials}
        multiline
        maxLength={300}
        placeholder="Шкаф изъят, стоит в аллее №69"
        style={styles.wideInput}
      />

      {error ? (
        <ScrollIntoView>
          <Text style={styles.error}>{error}</Text>
        </ScrollIntoView>
      ) : null}
    </Screen>
  );
}

/** Строка проверки: слева — название поля, справа — что написал инициатор. */
function ReviewRow({ label, value }: { label: string; value: string }) {
  return (
    <View style={styles.reviewRow}>
      <Text style={styles.reviewLabel}>{label}</Text>
      <Text style={styles.reviewValue} selectable>
        {value}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  hint: { fontSize: font.small, color: colors.muted },
  label: { fontSize: font.small, fontWeight: '600', color: colors.muted },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: space.s8 },
  newDept: { gap: space.s8 },
  phoneWarn: { gap: space.s8, padding: space.s12, borderRadius: radius.small, backgroundColor: colors.subtle, borderWidth: stroke.hair, borderColor: colors.border },
  phoneWarnText: { fontSize: font.small, color: colors.text },
  link: { fontSize: font.small, color: colors.secondary, fontWeight: '600' },
  error: { color: colors.danger, fontSize: font.body },
  // поля ввода выше: текст виден целиком, поле не уходит под клавиатуру (Screen + useKeepAboveKeyboard)
  tallInput: { minHeight: 128, textAlignVertical: 'top' },
  wideInput: { minHeight: 96, textAlignVertical: 'top' },
  reviewButtons: { gap: space.s8 },
  reviewRow: { gap: space.s4, paddingBottom: space.s8, borderBottomWidth: stroke.hair, borderBottomColor: colors.border },
  reviewLabel: { fontSize: font.small, fontWeight: '600', color: colors.muted },
  reviewValue: { fontSize: font.body, color: colors.text },
  reviewPhotos: { gap: space.s4 },
  reviewFile: { fontSize: font.list, lineHeight: lineHeight.list },
  fileRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: space.s8, paddingVertical: space.s4 },
  fileName: { fontSize: font.list, flex: 1 },
  fileRemove: { fontSize: font.caption, color: colors.danger },
  fileAdd: { borderWidth: stroke.outline, borderColor: colors.border, borderRadius: radius.small, paddingVertical: space.s8, paddingHorizontal: space.s12, alignItems: 'center', marginTop: space.s4 },
  fileAddText: { fontSize: font.list, color: colors.secondary },
  fileHint: { fontSize: font.caption, color: colors.muted, marginTop: space.s4 },
  thumbs: { flexDirection: 'row', flexWrap: 'wrap', gap: space.s8 },
  thumb: { width: 96, height: 96, borderRadius: radius.small, backgroundColor: colors.border },
});
