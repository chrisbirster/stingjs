import { expect, it } from 'vitest';
import {
  STING_PROTOCOL_VERSION,
  installNativeBridge,
  resetNativeBridgeForTests,
} from '@stingjs/core';
import { testIteratorSemantics } from './cases.js';
import { instrumentHost } from './instrumentation.js';

it('recovers a failed stream and ignores stale yields after replacement and disposal', async () => {
  installNativeBridge({
    getRuntimeInfo: () => JSON.stringify({
      protocolVersion: STING_PROTOCOL_VERSION,
      platform: 'ios',
      modules: {},
    }),
    createElement() {},
    createTextNode() {},
    replaceText() {},
    setProperty() {},
    insertNode() {},
    removeNode() {},
    setEventEnabled() {},
    callModuleSync: () => JSON.stringify({ ok: true, value: null }),
  });
  const instrumentation = instrumentHost();
  try {
    await testIteratorSemantics({
      assert(name, condition, detail) {
        expect(condition, detail === undefined ? name : `${name}: ${detail}`).toBe(true);
      },
      metric() {},
      now: () => performance.now(),
    }, instrumentation);
    expect(instrumentation.host.root.children).toHaveLength(0);
  } finally {
    instrumentation.restore();
    resetNativeBridgeForTests();
  }
});
