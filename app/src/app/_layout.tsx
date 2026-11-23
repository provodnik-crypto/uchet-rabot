import { useFonts } from 'expo-font';
import { Stack, usePathname } from 'expo-router';
import { useEffect } from 'react';
import { StatusBar } from 'expo-status-bar';
import { ActivityIndicator, StyleSheet, View } from 'react-native';
import { Text } from '../components/Text';
import { SafeAreaProvider } from 'react-native-safe-area-context';
import { BigButton } from '../components/BigButton';
import { UpdateBanner } from '../components/UpdateBanner';
import { AppDialogHost } from '../components/AppDialog';
import { AuthProvider, useAuth } from '../lib/auth';
import { installCrashLog, setCurrentScreen } from '../lib/errorLog';
import { useAppUpdate } from '../lib/appUpdate';
import { TourProvider } from '../lib/tour';
import { isConfigured } from '../lib/supabase';
import { setFontsReady } from '../components/Text';
import { colors, font, fontFiles, space } from '../theme';

installCrashLog();

export default function RootLayout() {
  const path = usePathname();
  useEffect(() => setCurrentScreen(path), [path]);
  return (
    <SafeAreaProvider>
      <AuthProvider>
        <StatusBar style="dark" />
        <TourProvider>
          <UpdateBanner />
          <AppDialogHost />
          <RootStack />
        </TourProvider>
      </AuthProvider>
    </SafeAreaProvider>
  );
}

function RootStack() {
  const { loading, session, me, accessError, loadError, retry, signOut } = useAuth();
  // при запуске — до 5 секунд ждём новое обновление, чтобы сразу открыть свежую версию
  const { starting } = useAppUpdate();
  // шрифт LM Main: не загрузился — приложение работает на системном
  const [fontsLoaded, fontError] = useFonts({
    [fontFiles.regular]: require('../../assets/fonts/LMMain-Regular.otf'),
    [fontFiles.demi]: require('../../assets/fonts/LMMain-DemiBold.otf'),
    [fontFiles.bold]: require('../../assets/fonts/LMMain-Bold.otf'),
  });
  const fontsDone = fontsLoaded || !!fontError;
  setFontsReady(fontsLoaded);

  if (!isConfigured) {
    return (
      <Centered>
        <Text style={styles.title}>Приложение не настроено</Text>
        <Text style={styles.text}>Не указан адрес сервера (EXPO_PUBLIC_SUPABASE_URL). Это нужно исправить при сборке.</Text>
      </Centered>
    );
  }
  if (loading || starting || !fontsDone) {
    return (
      <Centered>
        <ActivityIndicator size="large" color={colors.black} />
      </Centered>
    );
  }
  if (session && !me && !accessError) {
    return (
      <Centered>
        <Text style={styles.title}>Нет связи</Text>
        <Text style={styles.text}>{loadError ?? 'Не удалось загрузить данные пользователя.'}</Text>
        <BigButton title="Повторить" onPress={retry} />
        <BigButton title="Выйти" variant="secondary" onPress={signOut} />
      </Centered>
    );
  }

  const header = {
    headerStyle: { backgroundColor: colors.brand },
    headerTintColor: colors.black,
    headerTitleStyle: { fontWeight: '700' as const },
    contentStyle: { backgroundColor: colors.bg },
  };

  return (
    <Stack screenOptions={{ ...header, headerShown: false }}>
      <Stack.Protected guard={!session || !!accessError}>
        <Stack.Screen name="login" />
        <Stack.Screen name="claim" />
      </Stack.Protected>
      <Stack.Protected guard={!accessError && me?.role === 'master'}>
        <Stack.Screen name="(master)" />
      </Stack.Protected>
      <Stack.Protected guard={!accessError && me?.role === 'manager'}>
        <Stack.Screen name="(manager)" />
      </Stack.Protected>
      <Stack.Protected guard={!accessError && me?.role === 'initiator'}>
        <Stack.Screen name="(initiator)" />
      </Stack.Protected>
    </Stack>
  );
}

function Centered({ children }: { children: React.ReactNode }) {
  return <View style={styles.centered}>{children}</View>;
}

const styles = StyleSheet.create({
  centered: { flex: 1, backgroundColor: colors.bg, alignItems: 'stretch', justifyContent: 'center', padding: space.s24, gap: space.s16 },
  title: { fontSize: font.title, fontWeight: '700', textAlign: 'center' },
  text: { fontSize: font.body, textAlign: 'center', color: colors.muted },
});
