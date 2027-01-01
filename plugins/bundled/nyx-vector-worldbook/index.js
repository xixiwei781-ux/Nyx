// Nyx ABI2 插件入口：注册设置页槽位与提示词处理器。
import {createVectorProcessor} from './processor.js';

export async function activate({sdk: nyx}) {
  if (!nyx) throw new Error('sdk_unavailable');
  const registrations = [];
  let closed = false;
  let processor = null;
  const dispose = async () => {
    if (closed) return;
    closed = true;
    try { await processor?.clear?.(); } catch (_) {}
    for (const registration of registrations.reverse()) {
      try { await registration?.dispose?.(); } catch (_) {}
    }
    registrations.length = 0;
  };
  try {
    const ui = await Promise.resolve(nyx.ui.register({id: 'settings', slot: 'pluginSettings', label: '向量化世界书 · 决策检索设置'}))
      .catch(() => null);
    if (ui) registrations.push(ui);
    processor = createVectorProcessor({sdk: nyx, isCurrent: () => !closed});
    const registration = await nyx.extensions.registerPromptProcessor({
      id: 'vector-worldbook', priority: 10, callback: processor.process,
    });
    if (registration) registrations.push(registration);
    return {dispose};
  } catch (error) {
    await dispose();
    throw error;
  }
}
