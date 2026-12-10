(async () => {
  if (location.origin !== "http://127.0.0.1:47821" || location.pathname !== "/sync") return;
  const job = location.hash.slice(1);
  if (!/^[a-f0-9-]{36}$/i.test(job)) return;
  history.replaceState(null, "", "/sync");
  const label = document.getElementById("status");
  if (!label) return;
  label.textContent = "正在同步，请返回 Google Account Hub 查看各项进度。";
  for (let attempt = 0; attempt < 90; attempt++) {
    const result = await chrome.runtime.sendMessage({ type: "GAHUB_JOB", job }).catch(() => null);
    if (result?.ok) {
      label.textContent = "本轮检查已结束。请返回 App 查看结果，可以关闭此页。";
      return;
    }
    if (result?.httpStatus !== 404) break;
    await new Promise(resolve => setTimeout(resolve, 1000));
  }
  label.textContent = "任务已结束或无法连接。请返回 App 查看各项结果或重试。";
})();
