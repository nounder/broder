export function settingsFixture() {
  return {
    values: {
      'zoom.default': 1,
      'zoom.sites': { 'https://example.com': 1.25 },
      'permissions.location': 'ask',
      'permissions.microphone': 'ask',
      'permissions.camera': 'ask',
      'permissions.sites': { 'https://example.com': { microphone: 'block', camera: 'allow' } },
      'links.sites': { 'https://example.com': { magnet: { app: 'Transmission', default: true }, zoommtg: { app: '', default: false } } },
      'adblock.enabled': true,
      'display.highRefreshRate': false,
      'tabs.vertical': true,
      'tabs.trails': false,
      'tabs.addressBar': true,
      'tabs.navigationButtons': true,
      'tabs.reloadButton': true,
      'tabs.sidebarCut': false,
      'search.engine': 'duckduckgo',
      'search.agent': null,
      'search.default': 'engine',
      'appearance.appIcon': 'classic',
      'appearance.glass': 'regular',
      'appearance.frost': 1,
      'appearance.tint': null,
      'appearance.tintSecondary': null,
      'appearance.tintStrength': 0.4,
      'appearance.gradientAngle': 135,
      'appearance.grain': 0,
      'appearance.framePadding': 3,
      'appearance.frameCorners': 'window',
      'appearance.frameRadius': 10,
      'appearance.frameBorder': 'subtle',
      'appearance.frameShadow': 0,
      'downloads.directory': '/Users/example/Downloads',
    },
    status: {
      private: false,
      defaultBrowser: { isDefault: false, pending: false, error: '' },
      passkeysAvailable: true,
      adblock: { installed: true, updating: false, status: '', summary: 'EasyList installed · 72,419 rules' },
      engines: [
        { id: 'duckduckgo', name: 'DuckDuckGo' }, { id: 'brave', name: 'Brave Search' },
        { id: 'kagi', name: 'Kagi' }, { id: 'ecosia', name: 'Ecosia' }, { id: 'google', name: 'Google' },
      ],
      agents: [{ id: 'codex', name: 'Codex', available: true }],
    },
  };
}
export function historyItem(id = '9223372036854775806') {
  return { id, title: '<img src=x onerror="alert(1)"> & café 日本語', url: 'https://example.com/?q=<script>alert(1)</script>', visitedAt: 1792548000 };
}
export function extensionFixture() {
  return {
    id: 'abcdefghijklmnopabcdefghijklmnop', name: 'Reading Helper', version: '1.0',
    description: 'Tools for reading pages.', enabled: true, active: true, restartRequired: false, icon: null,
    permissions: ['storage', 'activeTab'], origins: ['https://example.com/*'],
    warnings: ['Some WebKit APIs differ from Chrome.'], error: '',
    logPath: '/Users/example/Library/Logs/Origami/Extensions/abcdefghijklmnopabcdefghijklmnop.log',
  };
}
export function extensionsFixture() {
  return { items: [], pending: null, busy: false, private: false, installError: '', logPath: '/Users/example/Library/Logs/Origami/extensions.log' };
}
