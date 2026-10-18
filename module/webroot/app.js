(() => {
  const urlText = 'http://127.0.0.1:9527/ui/';
  const apiUrl = 'http://127.0.0.1:9527/api';
  const CTL = '/data/adb/honk/scripts/honk-ctl';
  const status = document.getElementById('status');
  const statusText = document.getElementById('status-text');
  const output = document.getElementById('output');

  const setStatus = (text, cls) => {
    statusText.textContent = text;
    status.classList.remove('ok', 'warn');
    if (cls) status.classList.add(cls);
  };

  const showOutput = (text) => {
    const value = String(text || '').trim();
    output.hidden = !value;
    output.textContent = value;
  };

  document.getElementById('copy').addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(urlText);
      setStatus('地址已复制', 'ok');
    } catch {
      // Fallback for WebViews without the async clipboard API.
      const range = document.createRange();
      const node = document.getElementById('url');
      range.selectNodeContents(node);
      const sel = window.getSelection();
      sel.removeAllRanges();
      sel.addRange(range);
      setStatus('已选中地址，请长按复制', 'warn');
    }
  });

  // KernelSU, MMRL and APatch WebViews expose slightly different bridges.
  // Do not assume a particular exec() signature; try the common ones.
  const bridge = window.ksu || window.KernelSU || null;

  const invoke = (raw, done) => {
    if (!bridge || typeof bridge.exec !== 'function') return false;
    const shell = `/system/bin/sh -c '${raw}'`;
    const variants = [
      () => bridge.exec(shell, {}, done),
      () => bridge.exec(shell, done),
      () => bridge.exec(raw, {}, done),
      () => bridge.exec(raw, done),
      () => {
        const result = bridge.exec(['/system/bin/sh', '-c', raw]);
        if (result && typeof result.then === 'function') {
          result
            .then((value) => done(0, typeof value === 'string' ? value : ''))
            .catch(() => done(1, ''));
          return;
        }
        throw new Error('unsupported array exec');
      },
    ];
    for (const variant of variants) {
      try {
        variant();
        return true;
      } catch {
        // try the next bridge shape
      }
    }
    return false;
  };

  const runCtl = (args, done) => {
    const raw = `${CTL} ${args}`;
    const ok = invoke(raw, (code, out, err) => {
      const text = [String(out || '').trim(), String(err || '').trim()]
        .filter(Boolean)
        .join('\n');
      if (done) done(code, text);
    });
    if (!ok) {
      setStatus('WebUI 命令通道不可用；状态以 API 探测为准', 'warn');
    }
    return ok;
  };

  // The native API is the source of truth for "is the engine up?"; it does
  // not depend on the manager's shell bridge at all. If the CLI status
  // command did work, do not let the API probe overwrite its detail.
  let cliStatusKnown = false;
  const probeApi = () => {
    fetch(apiUrl, { mode: 'no-cors', cache: 'no-store' })
      .then(() => {
        if (!cliStatusKnown) setStatus('honk-core 正在运行（API 可访问）', 'ok');
      })
      .catch(() => {
        if (!cliStatusKnown) setStatus('honk-core 未运行 / API 不可达', 'warn');
      });
  };

  const refreshStatus = () => {
    probeApi();
    runCtl('status', (code, text) => {
      if (!text) return;
      showOutput(text);
      if (code === 0) {
        const running = /running:\s+yes/i.test(text);
        cliStatusKnown = true;
        setStatus(running ? 'honk-core 正在运行' : 'honk-core 未运行', running ? 'ok' : 'warn');
      }
    });
  };

  document.getElementById('start').addEventListener('click', () => {
    cliStatusKnown = false;
    setStatus('正在启动…', 'warn');
    runCtl('start', (code, text) => {
      showOutput(text);
      setStatus(code === 0 ? '启动完成' : '启动失败，请查看输出/日志', code === 0 ? 'ok' : 'warn');
      setTimeout(refreshStatus, 800);
    });
    setTimeout(refreshStatus, 1500);
  });

  document.getElementById('stop').addEventListener('click', () => {
    cliStatusKnown = false;
    setStatus('正在停止…', 'warn');
    runCtl('stop', (code, text) => {
      showOutput(text);
      setStatus(code === 0 ? '已停止' : '停止返回错误', code === 0 ? 'ok' : 'warn');
      setTimeout(refreshStatus, 500);
    });
    setTimeout(refreshStatus, 1500);
  });

  document.getElementById('geo').addEventListener('click', () => {
    setStatus('已开始下载 geo（约 28 MB），完成后自动重启', 'warn');
    // Detach the 28 MB download from the WebView callback.
    const raw = `( ${CTL} fetch-geo >/data/adb/honk/run/geo.log 2>&1 & )`;
    const ok = invoke(raw, (code, text) => {
      showOutput(text);
      if (code !== 0) setStatus('无法启动 geo 下载，请查看输出', 'warn');
    });
    if (!ok) setStatus('WebUI 命令通道不可用，请用终端执行 honk-ctl fetch-geo', 'warn');
    setTimeout(refreshStatus, 2000);
  });

  document.getElementById('refresh').addEventListener('click', refreshStatus);

  // Keep the manager page useful even when the shell bridge is absent or
  // broken: the API probe still shows the real engine state.
  probeApi();
  setInterval(probeApi, 5000);
  if (bridge && typeof bridge.exec === 'function') {
    setTimeout(refreshStatus, 300);
  }
})();
