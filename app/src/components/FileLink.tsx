import { useEffect, useState } from 'react';
import { Linking, Pressable, StyleSheet } from 'react-native';
import { signedUrls } from '../lib/workPhotos';
import { colors, font } from '../theme';
import { Text } from './Text';

/** Файл-вложение: подписанная ссылка → открыть системным просмотрщиком (оттуда можно скачать и распечатать). */
export function FileLink({ path, name }: { path: string; name: string }) {
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => {
    let alive = true;
    signedUrls([path])
      .then((m) => {
        if (alive) setUrl(m[path] ?? null);
      })
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, [path]);
  const open = async () => {
    let u = url;
    if (!u) {
      try {
        const m = await signedUrls([path]);
        u = m[path] ?? null;
        if (u) setUrl(u);
      } catch {
        return;
      }
    }
    if (u) Linking.openURL(u).catch(() => {});
  };
  return (
    <Pressable onPress={open} accessibilityRole="link" accessibilityLabel={`Открыть файл ${name}`}>
      <Text style={styles.fileLink}>📎 {name}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  fileLink: { fontSize: font.body, color: colors.info, textDecorationLine: 'underline' },
});
