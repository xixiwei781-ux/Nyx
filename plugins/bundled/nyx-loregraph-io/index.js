// Nyx ABI2 插件：资料库导入导出（聊天页顶部栏按钮 / 输入框工具条快捷入口 / 插件设置页）。
// 依赖宿主 sdk.loregraph（Nyx 0.2.8 功能扩展版起提供）：文件导出走系统另存对话框，导入走系统文件选择器。

const TITLE = '资料库导入导出';

const errorText = (result, fallback) =>
  (result && typeof result.error === 'string' && result.error) || fallback;

const messageOf = error =>
  error && typeof error.message === 'string' && error.message
    ? error.message
    : String(error);

export async function activate({sdk}) {
  if (!sdk) throw new Error('sdk_unavailable');
  const api = sdk.loregraph;
  if (!api) throw new Error('loregraph_unavailable');

  const registrations = [];
  let closed = false;
  let unsubscribeSettings = null;

  const notify = async (message, kind = 'info') => {
    if (closed) return;
    try {
      await sdk.ui.notify({
        title: TITLE,
        message,
        kind,
        durationMs: kind === 'error' ? 5200 : 3400,
      });
    } catch (_) {
      // 通知失败不影响导入导出本身
    }
  };

  const readSettings = async () => {
    let raw = {};
    try {
      raw = (await sdk.settings.read()) || {};
    } catch (_) {
      raw = {};
    }
    return {
      includeMemory: raw.includeMemory !== false,
      confirmReplace: raw.confirmReplace !== false,
      showComposerChip: raw.showComposerChip === true,
    };
  };

  const describe = info =>
    `当前有 ${info.libraries} 个资料库（${info.nodes} 个节点、${info.edges} 条关系）、` +
    `${info.banks} 个对话记忆库（${info.items} 条归档）。`;

  const exportText = r => {
    const memory = r.includeMemory
      ? `，含 ${r.banks} 个对话记忆库（${r.items} 条归档）`
      : '，不含每对话记忆库';
    return (
      `已导出 ${r.libraries} 个资料库（${r.nodes} 个节点）${memory}。` +
      (r.fileName ? `\n文件名：${r.fileName}` : '')
    );
  };

  const importText = r => {
    if (r.mode === 'replace') {
      return (
        `覆盖导入完成：导入 ${r.importedLibraries} 个库 / ${r.importedNodes} 个节点。` +
        `\n现在共 ${r.totalLibraries} 个资料库（${r.totalNodes} 个节点）、` +
        `${r.totalBanks} 个记忆库（${r.totalItems} 条）。`
      );
    }
    return (
      `合并导入完成：新增 ${r.addedLibraries} 个库、按 ID 合并 ${r.mergedLibraries} 个库；` +
      `新增 ${r.addedNodes} 个节点、更新 ${r.updatedNodes} 个节点、处理记忆库条目 ${r.mergedBankItems} 条。` +
      `\n现在共 ${r.totalLibraries} 个资料库（${r.totalNodes} 个节点）。`
    );
  };

  const exportToFile = async () => {
    try {
      const settings = await readSettings();
      const result = await api.exportFile({
        includeMemory: settings.includeMemory,
        suggestedName: '',
      });
      if (!result || result.ok !== true) {
        await notify(`导出失败：${errorText(result, '未知错误')}`, 'error');
        return;
      }
      if (result.cancelled) {
        await notify('已取消导出。');
        return;
      }
      await notify(exportText(result), 'success');
    } catch (error) {
      await notify(`导出失败：${messageOf(error)}`, 'error');
    }
  };

  const importFromFile = async mode => {
    try {
      const result = await api.importFile({mode});
      if (!result || result.ok !== true) {
        await notify(`导入失败：${errorText(result, '文件格式无效')}`, 'error');
        return;
      }
      if (result.cancelled) {
        await notify('已取消导入。');
        return;
      }
      const file = result.fileName ? `\n文件：${result.fileName}` : '';
      await notify(importText(result) + file, 'success');
    } catch (error) {
      await notify(`导入失败：${messageOf(error)}`, 'error');
    }
  };

  const importReplace = async () => {
    let settings;
    try {
      settings = await readSettings();
    } catch (_) {
      settings = {confirmReplace: true};
    }
    if (settings.confirmReplace) {
      const confirm = await sdk.ui.popup({
        kind: 'confirm',
        title: '覆盖导入资料库',
        message:
          '覆盖导入会清空当前全部资料库与每对话记忆库，再写入所选文件的内容（召回与预算设置保留）。\n确定继续并选择文件吗？',
        confirmLabel: '选择文件…',
        cancelLabel: '取消',
      });
      if (!confirm || confirm.code !== 1) {
        await notify('已取消。');
        return;
      }
    }
    await importFromFile('replace');
  };

  const openMenu = async () => {
    if (closed) return;
    let info;
    try {
      info = await api.info();
    } catch (error) {
      await notify(`读取资料库统计失败：${messageOf(error)}`, 'error');
      return;
    }
    if (!info || info.ok !== true) {
      await notify(`读取资料库统计失败：${errorText(info, '未知错误')}`, 'error');
      return;
    }
    const settings = await readSettings();
    let choice = null;
    try {
      choice = await sdk.ui.popup({
        kind: 'confirm',
        title: TITLE,
        message:
          `${describe(info)}\n` +
          `当前导出设置：${settings.includeMemory ? '包含' : '不包含'}每对话记忆库（可在插件设置中修改）。\n\n` +
          '· 导出到文件：选择保存位置，生成 .json 文件\n' +
          '· 导入（合并）：按资料库 / 节点 ID 合并，同一 ID 以导入内容为准\n' +
          '· 导入（覆盖）：清空现有资料库与记忆库后导入（保留本地召回设置）',
        confirmLabel: '导出到文件',
        cancelLabel: '关闭',
        customButtons: ['导入文件（合并）', '导入文件（覆盖）'],
      });
    } catch (_) {
      return;
    }
    const code = choice && choice.code;
    if (code === 1) {
      await exportToFile();
    } else if (code === 1001) {
      await importFromFile('merge');
    } else if (code === 1002) {
      await importReplace();
    }
  };

  const safeRegister = async value => {
    if (closed) return null;
    try {
      const result = await sdk.ui.register(value);
      if (result && typeof result.dispose === 'function') {
        registrations.push(result);
      }
      return result;
    } catch (_) {
      return null;
    }
  };

  let chipRegistration = null;
  const syncComposerChip = async show => {
    if (show && !chipRegistration) {
      chipRegistration = await safeRegister({
        id: 'lore-io-chip',
        slot: 'composerToolbar',
        label: '资料库',
        iconName: 'library',
        priority: 40,
        action: openMenu,
      });
    } else if (!show && chipRegistration) {
      const current = chipRegistration;
      chipRegistration = null;
      const index = registrations.indexOf(current);
      if (index >= 0) registrations.splice(index, 1);
      try {
        await current.dispose();
      } catch (_) {}
    }
  };

  try {
    await safeRegister({
      id: 'lore-io-open',
      slot: 'chatAppBarActions',
      label: TITLE,
      iconName: 'library',
      priority: 60,
      action: openMenu,
    });
    await safeRegister({
      id: 'lore-io-settings',
      slot: 'pluginSettings',
      label: TITLE,
      subtitle: '导出 / 导入资料库 JSON，合并或覆盖',
      iconName: 'library',
    });
    const settings = await readSettings();
    await syncComposerChip(settings.showComposerChip);
    unsubscribeSettings = await sdk.settings.subscribe(async () => {
      if (closed) return;
      try {
        const next = await readSettings();
        await syncComposerChip(next.showComposerChip);
      } catch (_) {}
    }, 'lore-io-settings-watch');
    return {
      dispose: async () => {
        if (closed) return;
        closed = true;
        for (const registration of registrations.reverse()) {
          try {
            await registration?.dispose?.();
          } catch (_) {}
        }
        registrations.length = 0;
        try {
          await unsubscribeSettings?.();
        } catch (_) {}
      },
    };
  } catch (error) {
    closed = true;
    for (const registration of registrations.reverse()) {
      try {
        await registration?.dispose?.();
      } catch (_) {}
    }
    throw error;
  }
}
