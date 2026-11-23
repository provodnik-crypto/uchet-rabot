import { Keyboard, Modal, Pressable, StyleSheet, View } from 'react-native';
import { useEffect, useState } from 'react';
import { colors, font, lineHeight, radius, space } from '../theme';
import { BigButton } from './BigButton';
import { Text } from './Text';

/**
 * Диалог в дизайне приложения — замена системному Alert.alert, у которого системные шрифты
 * и вид старого Android (жалоба заказчика 23.11: «Готово — Заявка № … отправлена»).
 * Плюс: перед показом прячем клавиатуру — она не должна перекрывать текст диалога.
 *
 * Использование: openDialog({ title, message, buttons }) → Promise с номером нажатой кнопки.
 * Кнопки: style 'default' — жёлтая, 'cancel' — белая с обводкой, 'destructive' — красная.
 * Единственная кнопка всегда жёлтая. Очередь: следующий диалог показывается после закрытия.
 */
export type DialogButton = {
  text: string;
  style?: 'default' | 'cancel' | 'destructive';
  onPress?: () => void;
};

export type DialogRequest = {
  title: string;
  message?: string;
  buttons: DialogButton[];
};

type Item = { req: DialogRequest; resolve: (index: number) => void };

const queue: Item[] = [];
const subs = new Set<() => void>();

export function openDialog(req: DialogRequest): Promise<number> {
  return new Promise((resolve) => {
    queue.push({ req, resolve });
    subs.forEach((f) => f());
  });
}

/** Вешается один раз в корневом layout: рисует диалоги поверх любых экранов. */
export function AppDialogHost() {
  const [active, setActive] = useState<Item | null>(null);
  useEffect(() => {
    const sync = () => setActive((cur) => cur ?? queue.shift() ?? null);
    sync();
    subs.add(sync);
    return () => {
      subs.delete(sync);
    };
  }, []);
  // клавиатура не должна перекрывать диалог (жалоба 23.11: подтверждение заявки под клавиатурой)
  useEffect(() => {
    if (active) Keyboard.dismiss();
  }, [active]);

  if (!active) return null;
  const close = (index: number) => {
    active.resolve(index);
    active.req.buttons[index]?.onPress?.();
    setActive(queue.shift() ?? null);
  };
  const single = active.req.buttons.length === 1;
  const cancelIndex = active.req.buttons.findIndex((b) => b.style === 'cancel');
  return (
    <Modal transparent visible animationType="fade" statusBarTranslucent onRequestClose={() => cancelIndex >= 0 && close(cancelIndex)}>
      <View style={styles.backdrop}>
        <View style={styles.card} accessibilityViewIsModal>
          <Text style={styles.title}>{active.req.title}</Text>
          {active.req.message ? <Text style={styles.message}>{active.req.message}</Text> : null}
          <View style={styles.buttons}>
            {active.req.buttons.map((b, i) => (
              <BigButton
                key={`${i}-${b.text}`}
                title={b.text}
                variant={single ? 'primary' : b.style === 'destructive' ? 'danger' : b.style === 'cancel' ? 'secondary' : 'primary'}
                size="mid"
                onPress={() => close(i)}
              />
            ))}
          </View>
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { position: 'absolute', top: 0, left: 0, right: 0, bottom: 0, backgroundColor: colors.overlayStrong, alignItems: 'center', justifyContent: 'center', padding: space.s24 },
  card: { backgroundColor: colors.card, borderRadius: radius.card, padding: space.s24, gap: space.s16, width: '100%' },
  title: { fontSize: font.title, fontWeight: '700' },
  message: { fontSize: font.body, lineHeight: lineHeight.body },
  buttons: { gap: space.s8 },
});
