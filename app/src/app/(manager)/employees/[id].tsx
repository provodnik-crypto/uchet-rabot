import { Stack, useLocalSearchParams } from 'expo-router';
import { useEffect, useState } from 'react';
import { Pressable, StyleSheet, View } from 'react-native';
import { Text } from '../../../components/Text';
import { AccountForm } from '../../../components/AccountForm';
import { Avatar } from '../../../components/Avatar';
import { BigButton } from '../../../components/BigButton';
import { Card } from '../../../components/Card';
import { Field } from '../../../components/Field';
import { Screen } from '../../../components/Screen';
import { StateView } from '../../../components/StateView';
import { useAuth } from '../../../lib/auth';
import { adminUsers, getEmployeeInfo, initialError, nameError, roleLabel, updateEmployee } from '../../../lib/employees';
import { humanError } from '../../../lib/errors';
import { loginError, normalizeLogin } from '../../../lib/login';
import { passwordError } from '../../../lib/password';
import { refreshEmployeeIcons, useEmployeeIcons } from '../../../lib/employeeIcons';
import { TOOL_ICONS } from '../../../lib/toolIcons';
import { releaseBeforeDeactivate } from '../../../lib/settle';
import { useFocusQuery } from '../../../lib/useQuery';
import { colors, font, radius, size, space, stroke } from '../../../theme';

export default function EmployeeScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const employeeId = Number(id);
  const { me } = useAuth();
  const icons = useEmployeeIcons();
  const { data: emp, error, loading, reload } = useFocusQuery(() => getEmployeeInfo(employeeId));

  const [name, setName] = useState('');
  const [initial, setInitial] = useState('');
  const [login, setLogin] = useState('');
  const [password, setPassword] = useState('');
  const [fieldErrors, setFieldErrors] = useState<Record<string, string | null>>({});
  const [message, setMessage] = useState<{ text: string; ok: boolean } | null>(null);
  const [busy, setBusy] = useState<string | null>(null);

  useEffect(() => {
    if (emp) {
      setName(emp.first_name);
      setInitial(emp.last_initial ?? '');
    }
  }, [emp]);

  async function run(key: string, fn: () => Promise<unknown>, okText: string) {
    setBusy(key);
    setMessage(null);
    try {
      await fn();
      setMessage({ text: okText, ok: true });
      setPassword('');
      await reload();
    } catch (e) {
      setMessage({ text: humanError(e), ok: false });
    } finally {
      setBusy(null);
    }
  }

  if (!emp) {
    return (
      <Screen>
        <StateView loading={loading} error={error} onRetry={reload} />
      </Screen>
    );
  }

  const isSelf = emp.id === me?.id;
  const canLogin = emp.role !== 'service';
  const gradeLabel = emp.grade === 2 ? 'Менеджер отдела' : emp.grade === 3 ? 'Руководитель сектора' : 'Сотрудник';

  return (
    <Screen>
      <Stack.Screen options={{ title: emp.display_name }} />
      <Card style={styles.card}>
        <Avatar name={emp.display_name} icon={icons[emp.id]} size={size.avatarBig} />
        <Text style={styles.meta}>
          {roleLabel[emp.role]} · {emp.is_active ? 'активен' : 'отключён'}
        </Text>
        {emp.role === 'initiator' ? (
          <Text style={styles.meta}>
            {gradeLabel}
            {emp.department_name ? ` · ${emp.department_name}` : ''}
            {emp.position_name ? ` · ${emp.position_name}` : ''}
          </Text>
        ) : null}
        {emp.role === 'initiator' ? (
          <Text style={styles.meta}>
            {emp.work_phone ? `Рабочий тел. ${emp.work_phone}` : ''}
            {emp.work_phone && emp.mobile ? ' · ' : ''}
            {emp.mobile ? `Мобильный ${emp.mobile}` : ''}
            {!emp.work_phone && !emp.mobile && emp.ldap_code ? `LDAP ${emp.ldap_code}` : ''}
            {emp.work_phone || emp.mobile ? (emp.ldap_code ? ` · LDAP ${emp.ldap_code}` : '') : ''}
          </Text>
        ) : null}
        {emp.role === 'service' ? null : (
          <>
            <Field label="Имя" value={name} onChangeText={setName} error={fieldErrors.name} />
            <Field
              label="Первая буква фамилии"
              value={initial}
              onChangeText={(t) => setInitial(t.toUpperCase())}
              maxLength={1}
              autoCapitalize="characters"
              error={fieldErrors.initial}
            />
            <BigButton
              title="Сохранить имя"
              variant="secondary"
              disabled={!name.trim() || (name.trim() === emp.first_name && initial.trim() === (emp.last_initial ?? ''))}
              loading={busy === 'name'}
              onPress={() => {
                const e = { name: nameError(name), initial: initialError(initial) };
                setFieldErrors(e);
                if (e.name || e.initial) return;
                run('name', () => updateEmployee(emp.id, { first_name: name.trim(), last_initial: initial.trim() || null }), 'Имя сохранено');
              }}
            />
            <Text style={styles.h}>Значок</Text>
            <View style={styles.icons}>
              {TOOL_ICONS.map((t) => (
                <Pressable
                  key={t.id}
                  accessibilityRole="button"
                  accessibilityLabel={t.name}
                  accessibilityState={{ disabled: busy !== null, selected: t.id === emp.icon }}
                  disabled={busy !== null}
                  onPress={() =>
                    t.id !== emp.icon &&
                    run('icon', async () => {
                      await updateEmployee(emp.id, { icon: t.id });
                      await refreshEmployeeIcons();
                    }, `Значок: ${t.name.toLowerCase()}`)
                  }
                  style={[styles.iconCell, t.id === emp.icon && styles.iconSelected]}
                >
                  <Avatar name={t.name} icon={t.id} size={size.avatar} />
                </Pressable>
              ))}
            </View>
          </>
        )}
      </Card>

      {canLogin && !emp.has_account && emp.role === 'initiator' ? (
        <Card style={styles.card}>
          <Text style={styles.h}>Учётная запись</Text>
          <Text style={styles.hint}>
            Пароль инициатор придумает сам: он ставит приложение и на экране входа выбирает «Регистрация по LDAP».
            Его LDAP: {emp.ldap_code ?? '—'}. Передайте номер лично.
          </Text>
        </Card>
      ) : null}

      {canLogin && !emp.has_account && emp.role !== 'initiator' ? (
        <Card style={styles.card}>
          <Text style={styles.h}>Создать учётную запись</Text>
          <AccountForm
            login={{ value: login, onChange: setLogin, error: fieldErrors.login }}
            password={password}
            onPassword={setPassword}
            passwordError={fieldErrors.password}
          />
          <BigButton
            title="Создать вход"
            loading={busy === 'create'}
            onPress={() => {
              const e = { login: loginError(login), password: passwordError(password) };
              setFieldErrors(e);
              if (e.login || e.password) return;
              run(
                'create',
                () => adminUsers({ action: 'create', employee_id: emp.id, login: normalizeLogin(login), password }),
                'Учётная запись создана',
              );
            }}
          />
        </Card>
      ) : null}

      {canLogin && emp.has_account ? (
        <Card style={styles.card}>
          <Text style={styles.h}>Логин: {emp.login}</Text>
          <AccountForm password={password} onPassword={setPassword} passwordError={fieldErrors.password} />
          <BigButton
            title="Сменить пароль"
            loading={busy === 'password'}
            onPress={() => {
              const pe = passwordError(password);
              setFieldErrors({ password: pe });
              if (pe) return;
              run('password', () => adminUsers({ action: 'set_password', employee_id: emp.id, password }), 'Пароль изменён');
            }}
          />
        </Card>
      ) : null}

      {message ? <Text style={[styles.msg, { color: message.ok ? colors.success : colors.danger }]}>{message.text}</Text> : null}

      {canLogin && !isSelf ? (
        <BigButton
          title={emp.is_active ? 'Отключить сотрудника' : 'Включить сотрудника'}
          variant={emp.is_active ? 'danger' : 'primary'}
          loading={busy === 'active'}
          onPress={async () => {
            // отключение: подтверждение со списком его заявок; заявки освобождаются, про работы — решение руководителя
            if (emp.is_active) {
              try {
                if (!(await releaseBeforeDeactivate(emp.id, emp.display_name))) return;
              } catch (e) {
                setMessage({ ok: false, text: humanError(e) });
                return;
              }
            }
            run(
              'active',
              () => adminUsers({ action: 'set_active', employee_id: emp.id, active: !emp.is_active }),
              emp.is_active ? 'Сотрудник отключён: войти больше не сможет, история сохранена, его заявки свободны' : 'Сотрудник включён',
            );
          }}
        />
      ) : null}
    </Screen>
  );
}

const styles = StyleSheet.create({
  card: { gap: space.s12 },
  meta: { color: colors.muted, fontSize: font.small },
  h: { fontSize: font.body, fontWeight: '700' },
  hint: { color: colors.muted, fontSize: font.small },
  msg: { fontSize: font.body },
  icons: { flexDirection: 'row', flexWrap: 'wrap', gap: space.s6 },
  iconCell: { padding: space.s2, borderRadius: radius.round, borderWidth: stroke.outline, borderColor: 'transparent' },
  iconSelected: { borderColor: colors.black },
});
