import type { CapacitorConfig } from '@capacitor/cli';

const config: CapacitorConfig = {
  appId: 'com.showmitra.app',
  appName: 'ShowMitra',
  webDir: 'www',
  server: {
    androidScheme: 'https',
    iosScheme: 'https'
  }
};

export default config;
