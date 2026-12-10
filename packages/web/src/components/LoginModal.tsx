import React, { useEffect, useRef, useState } from "react";
import type { BrowserEnvironmentInfo, RemoteLoginSessionInfo } from "@gahub/shared";
import { CheckCircle2, Globe, Keyboard, Loader2, Monitor, ShieldCheck, X } from "lucide-react";
import { api, buildWebSocketUrl } from "../lib/api.js";

export function LoginModal({
  session,
  env,
  onClose,
  onToast,
}: {
  session: RemoteLoginSessionInfo;
  env: BrowserEnvironmentInfo;
  onClose: () => void;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const wsRef = useRef<WebSocket | null>(null);
  const [frameSize, setFrameSize] = useState({ width: 1024, height: 760 });
  const [quickInput, setQuickInput] = useState("");
  const [confirming, setConfirming] = useState(false);

  useEffect(() => {
    if (session.mode !== "remote_viewport" || !session.wsPath) return;
    if (["completed", "cancelled", "failed"].includes(session.status)) return;

    const ws = new WebSocket(buildWebSocketUrl(session.wsPath));
    wsRef.current = ws;

    ws.onmessage = (ev) => {
      try {
        const msg = JSON.parse(ev.data as string) as {
          type: string;
          data?: string;
          width?: number;
          height?: number;
        };
        if (msg.type === "frame" && msg.data && canvasRef.current) {
          if (msg.width && msg.height) {
            setFrameSize({ width: msg.width, height: msg.height });
          }
          const img = new Image();
          img.onload = () => {
            const ctx = canvasRef.current?.getContext("2d");
            if (ctx && canvasRef.current) {
              ctx.drawImage(img, 0, 0, canvasRef.current.width, canvasRef.current.height);
            }
          };
          img.src = `data:image/jpeg;base64,${msg.data}`;
        }
      } catch {
        // ignore
      }
    };

    return () => {
      ws.close();
      wsRef.current = null;
    };
  }, [session.loginId, session.mode, session.wsPath, session.status]);

  const sendInput = (payload: Record<string, unknown>) => {
    if (wsRef.current && wsRef.current.readyState === WebSocket.OPEN) {
      wsRef.current.send(JSON.stringify(payload));
    }
  };

  const mapCoords = (e: React.MouseEvent<HTMLCanvasElement>) => {
    const rect = e.currentTarget.getBoundingClientRect();
    const x = ((e.clientX - rect.left) / rect.width) * frameSize.width;
    const y = ((e.clientY - rect.top) / rect.height) * frameSize.height;
    return { x, y };
  };

  const handleConfirm = async () => {
    setConfirming(true);
    try {
      await api.confirmLogin(session.loginId);
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "确认登录失败");
    } finally {
      setConfirming(false);
    }
  };

  const handleCancel = async () => {
    await api.cancelLogin(session.loginId).catch(() => {});
    onClose();
  };

  const handleQuickTextSend = (e: React.FormEvent) => {
    e.preventDefault();
    if (!quickInput) return;
    sendInput({ type: "insertText", text: quickInput });
    setQuickInput("");
  };

  const isTerminal = ["completed", "cancelled", "failed"].includes(session.status);

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/75 p-4 backdrop-blur-xs">
      <div
        className={`w-full ${
          session.mode === "remote_viewport" ? "max-w-5xl" : "max-w-xl"
        } overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-2xl dark:border-slate-800 dark:bg-slate-900`}
      >
        <div className="flex items-center justify-between border-b border-slate-200 px-5 py-4 dark:border-slate-800">
          <div className="flex items-center gap-3">
            <div className="flex h-9 w-9 items-center justify-center rounded-xl bg-blue-500/12 text-blue-600 dark:text-blue-400">
              {session.mode === "desktop" ? <Monitor className="h-5 w-5" /> : <Globe className="h-5 w-5" />}
            </div>
            <div>
              <h3 className="text-base font-semibold text-slate-900 dark:text-white">
                {session.mode === "desktop" ? "独立正版 Chrome 安全登录" : "远程安全登录视口"}
              </h3>
              <p className="text-xs text-slate-500 dark:text-slate-400">{session.message}</p>
            </div>
          </div>
          <button
            type="button"
            onClick={isTerminal ? onClose : handleCancel}
            className="rounded-lg p-1.5 text-slate-400 hover:bg-slate-100 hover:text-slate-700 dark:hover:bg-slate-800"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="p-5">
          {session.mode === "desktop" ? (
            <div className="space-y-4">
              <div className="rounded-xl border border-blue-200 bg-blue-50/70 p-4 text-sm text-blue-900 dark:border-blue-900/60 dark:bg-blue-950/40 dark:text-blue-200">
                <div className="flex items-start gap-2.5">
                  <ShieldCheck className="mt-0.5 h-5 w-5 shrink-0 text-blue-600 dark:text-blue-400" />
                  <div className="space-y-1.5 text-xs leading-relaxed">
                    <p className="font-semibold">单账号隔离 Profile · 零扩展 · 100% 物理防串号</p>
                    <p>
                      已为你拉起本机正版 <strong>{env.chromeName || "Google Chrome"}</strong>（无任何自动化标识，完整支持 Passkey / 2FA / 安全密钥）。
                    </p>
                    <p>
                      登录进入 Google 账号页后，直接<strong>关闭该 Chrome 窗口</strong>（或点下方按钮），后端将立即利用热会话在后台无感知拉取全部存储分项、订阅、地区、家庭组与 GCP 信息。
                    </p>
                  </div>
                </div>
              </div>

              <div className="flex items-center justify-between pt-2">
                <span className="flex items-center gap-2 text-xs text-slate-500">
                  {session.status === "completed" ? (
                    <CheckCircle2 className="h-4 w-4 text-emerald-500" />
                  ) : (
                    <Loader2 className="h-4 w-4 animate-spin text-blue-500" />
                  )}
                  状态：{session.status}
                </span>
                <div className="flex items-center gap-2">
                  {!isTerminal && (
                    <>
                      <button
                        type="button"
                        onClick={handleCancel}
                        className="rounded-lg border border-slate-200 px-3.5 py-2 text-xs font-medium text-slate-600 hover:bg-slate-100 dark:border-slate-700 dark:text-slate-300 dark:hover:bg-slate-800"
                      >
                        取消
                      </button>
                      <button
                        type="button"
                        disabled={confirming}
                        onClick={handleConfirm}
                        className="inline-flex items-center gap-1.5 rounded-lg bg-blue-600 px-4 py-2 text-xs font-semibold text-white hover:bg-blue-700 disabled:opacity-50"
                      >
                        {confirming && <Loader2 className="h-3.5 w-3.5 animate-spin" />}
                        我已完成登录，立即同步
                      </button>
                    </>
                  )}
                  {isTerminal && (
                    <button
                      type="button"
                      onClick={onClose}
                      className="rounded-lg bg-slate-900 px-4 py-2 text-xs font-semibold text-white dark:bg-white dark:text-slate-900"
                    >
                      关闭
                    </button>
                  )}
                </div>
              </div>
            </div>
          ) : (
            <div className="space-y-3">
              <div className="flex flex-wrap items-center justify-between gap-2 rounded-xl bg-slate-100 px-3 py-2 text-xs dark:bg-slate-800/80">
                <span className="truncate font-mono text-slate-600 dark:text-slate-300">
                  {session.currentUrl || "https://accounts.google.com"}
                </span>
                <span className="flex items-center gap-1.5 text-emerald-600 dark:text-emerald-400">
                  <ShieldCheck className="h-3.5 w-3.5" />
                  登录成功后自动关闭并立即无感知采集
                </span>
              </div>

              <div className="relative overflow-hidden rounded-xl border border-slate-200 bg-slate-950 dark:border-slate-700">
                <canvas
                  ref={canvasRef}
                  width={frameSize.width}
                  height={frameSize.height}
                  tabIndex={0}
                  onMouseMove={(e) => {
                    const p = mapCoords(e);
                    sendInput({ type: "mouseMove", ...p });
                  }}
                  onMouseDown={(e) => {
                    e.currentTarget.focus();
                    const p = mapCoords(e);
                    sendInput({ type: "mouseDown", ...p, button: e.button === 2 ? "right" : "left", clickCount: 1 });
                  }}
                  onMouseUp={(e) => {
                    const p = mapCoords(e);
                    sendInput({ type: "mouseUp", ...p, button: e.button === 2 ? "right" : "left", clickCount: 1 });
                  }}
                  onWheel={(e) => {
                    const p = mapCoords(e);
                    sendInput({ type: "wheel", ...p, deltaX: e.deltaX, deltaY: e.deltaY });
                  }}
                  onKeyDown={(e) => {
                    e.preventDefault();
                    if (e.key.length === 1 && !e.ctrlKey && !e.metaKey) {
                      sendInput({ type: "insertText", text: e.key });
                    } else {
                      sendInput({ type: "keyDown", key: e.key, code: e.code });
                    }
                  }}
                  onKeyUp={(e) => {
                    e.preventDefault();
                    if (e.key.length > 1) {
                      sendInput({ type: "keyUp", key: e.key, code: e.code });
                    }
                  }}
                  className="mx-auto block max-h-[58vh] w-full cursor-pointer object-contain outline-none"
                />
              </div>

              <div className="flex flex-wrap items-center justify-between gap-3 pt-1">
                <form onSubmit={handleQuickTextSend} className="flex flex-1 items-center gap-2">
                  <Keyboard className="h-4 w-4 text-slate-400" />
                  <input
                    type="text"
                    value={quickInput}
                    onChange={(e) => setQuickInput(e.target.value)}
                    placeholder="先点击上方输入框，再在此输入/粘贴邮箱或验证码后回车发送（不落盘）"
                    className="flex-1 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs outline-none focus:border-blue-500 dark:border-slate-700 dark:bg-slate-950"
                  />
                  <button
                    type="submit"
                    className="rounded-lg border border-slate-200 px-3 py-1.5 text-xs font-medium hover:bg-slate-100 dark:border-slate-700 dark:hover:bg-slate-800"
                  >
                    发送文字
                  </button>
                  <button
                    type="button"
                    onClick={() => sendInput({ type: "keyDown", key: "Enter", code: "Enter" })}
                    className="rounded-lg border border-slate-200 px-3 py-1.5 text-xs font-medium hover:bg-slate-100 dark:border-slate-700 dark:hover:bg-slate-800"
                  >
                    回车
                  </button>
                </form>

                <div className="flex items-center gap-2">
                  {!isTerminal ? (
                    <>
                      <button
                        type="button"
                        onClick={handleCancel}
                        className="rounded-lg border border-slate-200 px-3 py-1.5 text-xs font-medium text-slate-600 hover:bg-slate-100 dark:border-slate-700 dark:text-slate-300"
                      >
                        取消
                      </button>
                      <button
                        type="button"
                        disabled={confirming}
                        onClick={handleConfirm}
                        className="inline-flex items-center gap-1.5 rounded-lg bg-blue-600 px-3.5 py-1.5 text-xs font-semibold text-white hover:bg-blue-700 disabled:opacity-50"
                      >
                        {confirming && <Loader2 className="h-3.5 w-3.5 animate-spin" />}
                        已登录，开始采集
                      </button>
                    </>
                  ) : (
                    <button
                      type="button"
                      onClick={onClose}
                      className="rounded-lg bg-slate-900 px-4 py-1.5 text-xs font-semibold text-white dark:bg-white dark:text-slate-900"
                    >
                      关闭
                    </button>
                  )}
                </div>
              </div>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
