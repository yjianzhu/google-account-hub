const HOST_NAME = "com.local.googleaccounthub.bridge";

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (!message || !message.bridgeAction) {
    return false;
  }

  const nativePayload = {
    action: message.bridgeAction,
    pageURL: message.pageURL || null,
    pageType: message.pageType || "auto",
    detectedEmail: message.detectedEmail || null,
    rawText: message.rawText || null,
  };

  chrome.runtime.sendNativeMessage(HOST_NAME, nativePayload, (response) => {
    if (chrome.runtime.lastError) {
      sendResponse({
        ok: false,
        error: chrome.runtime.lastError.message || "无法连接本地 gahub-bridge，请先运行安装脚本注册 Native Messaging。",
      });
      return;
    }
    sendResponse(response || { ok: false, error: "本地桥接无响应。" });
  });

  return true; // keep message channel open for async response
});
