import React, { useState } from "react";
import { formatGoogleOneBytes, type DashboardSnapshot } from "@gahub/shared";
import { Plus, Trash2, UserPlus, Users } from "lucide-react";
import { AccountAvatar, Card, Modal } from "../components/SharedUI.js";
import { api } from "../lib/api.js";

export function FamilyPage({
  snapshot,
  onToast,
}: {
  snapshot: DashboardSnapshot;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const [showNewGroup, setShowNewGroup] = useState(false);
  const [groupLabel, setGroupLabel] = useState("家庭组 A");
  const [managerId, setManagerId] = useState("");
  const [addingFamilyId, setAddingFamilyId] = useState<string | null>(null);
  const [memberAccId, setMemberAccId] = useState(snapshot.accountRows[0]?.id ?? "");
  const [memberRole, setMemberRole] = useState("member");

  const accountMap = new Map(snapshot.accountRows.map((r) => [r.id, r.account]));

  const handleCreateGroup = async (e: React.FormEvent) => {
    e.preventDefault();
    try {
      await api.saveFamilyGroup({ label: groupLabel, managerAccountId: managerId || null });
      setShowNewGroup(false);
      onToast("success", "已创建家庭组");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "创建失败");
    }
  };

  const handleAddMember = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!addingFamilyId || !memberAccId) return;
    try {
      await api.saveFamilyMember(addingFamilyId, { accountId: memberAccId, role: memberRole });
      setAddingFamilyId(null);
      onToast("success", "已添加家庭成员");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "添加失败");
    }
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-base font-bold text-slate-900 dark:text-white">家庭组与共享关系</h2>
          <p className="text-xs text-slate-500">
            后台同步自动按成员邮箱关联 Hub 内已有账号，并联动建立 Google One 共享存储池去重
          </p>
        </div>
        <button
          type="button"
          onClick={() => setShowNewGroup(true)}
          className="inline-flex items-center gap-1.5 rounded-xl bg-blue-600 px-3.5 py-2 text-xs font-semibold text-white hover:bg-blue-700"
        >
          <Plus className="h-3.5 w-3.5" />
          新建家庭组
        </button>
      </div>

      {snapshot.familyGroups.length === 0 ? (
        <Card className="py-16 text-center">
          <Users className="mx-auto h-10 w-10 text-slate-300 dark:text-slate-600" />
          <p className="mt-3 text-sm font-medium text-slate-600 dark:text-slate-300">暂无家庭组</p>
          <p className="mt-1 text-xs text-slate-400">登录并同步账号后自动识别 Google 家庭组，也可手工创建维护</p>
        </Card>
      ) : (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-2">
          {snapshot.familyGroups.map((group) => {
            const dirMembers = snapshot.familyDirectoryMembers.filter((m) => m.familyId === group.id);
            const linkedIds = new Set(dirMembers.map((d) => d.linkedAccountId).filter(Boolean));
            const extraMembers = snapshot.familyMembers.filter(
              (m) => m.familyId === group.id && !linkedIds.has(m.accountId)
            );
            return (
              <Card key={group.id} className="space-y-4">
                <div className="flex items-start justify-between gap-3">
                  <div>
                    <div className="flex items-center gap-2">
                      <h3 className="text-sm font-bold text-slate-900 dark:text-white">{group.label}</h3>
                      <span className="rounded-full bg-slate-100 px-2 py-0.5 text-[11px] font-medium text-slate-500 dark:bg-slate-800">
                        {dirMembers.length + extraMembers.length} 人
                      </span>
                    </div>
                    {group.notes && <p className="mt-0.5 text-xs text-slate-400">{group.notes}</p>}
                  </div>
                  <div className="flex items-center gap-1.5">
                    <button
                      type="button"
                      onClick={() => {
                        if (!memberAccId && snapshot.accountRows[0]) setMemberAccId(snapshot.accountRows[0].id);
                        setAddingFamilyId(group.id);
                      }}
                      className="inline-flex items-center gap-1 rounded-lg border border-slate-200 px-2.5 py-1 text-xs font-medium hover:bg-slate-50 dark:border-slate-700 dark:hover:bg-slate-800"
                    >
                      <UserPlus className="h-3.5 w-3.5" />
                      添加成员
                    </button>
                    <button
                      type="button"
                      onClick={() => api.deleteFamilyGroup(group.id)}
                      className="rounded-lg p-1.5 text-slate-400 hover:bg-rose-50 hover:text-rose-600 dark:hover:bg-rose-950/40"
                    >
                      <Trash2 className="h-3.5 w-3.5" />
                    </button>
                  </div>
                </div>

                <div className="space-y-2.5">
                  {dirMembers.map((dm) => {
                    const linked = dm.linkedAccountId ? accountMap.get(dm.linkedAccountId) : null;
                    return (
                      <div
                        key={dm.id}
                        className="flex items-center justify-between gap-3 rounded-xl border border-slate-100 bg-slate-50/60 px-3 py-2.5 dark:border-slate-800 dark:bg-slate-800/40"
                      >
                        <div className="flex min-w-0 items-center gap-2.5">
                          <AccountAvatar
                            name={dm.memberName || dm.memberEmail}
                            seed={dm.memberEmail}
                            verified={Boolean(linked?.isVerified)}
                            size="sm"
                          />
                          <div className="min-w-0">
                            <div className="flex items-center gap-1.5">
                              <span className="truncate text-xs font-semibold text-slate-900 dark:text-white">
                                {dm.memberName || dm.memberEmail}
                              </span>
                              {linked && (
                                <span className="rounded bg-blue-500/12 px-1.5 py-0.5 text-[10px] font-medium text-blue-600 dark:text-blue-400">
                                  已关联 Hub
                                </span>
                              )}
                            </div>
                            <p className="truncate text-[11px] text-slate-400">{dm.memberEmail}</p>
                          </div>
                        </div>
                        <div className="flex items-center gap-2">
                          {dm.storageUsedBytes != null && (
                            <span className="text-xs font-semibold tabular-nums text-slate-600 dark:text-slate-300">
                              {formatGoogleOneBytes(dm.storageUsedBytes)}
                            </span>
                          )}
                          <span
                            className={`rounded-full px-2 py-0.5 text-[11px] font-medium ${
                              dm.role === "manager"
                                ? "bg-indigo-500/12 text-indigo-600 dark:text-indigo-400"
                                : dm.role === "invited"
                                ? "bg-amber-500/15 text-amber-600"
                                : "bg-slate-200/70 text-slate-600 dark:bg-slate-700 dark:text-slate-300"
                            }`}
                          >
                            {dm.role === "manager" ? "管理员" : dm.role === "invited" ? "已邀请" : "成员"}
                          </span>
                        </div>
                      </div>
                    );
                  })}

                  {extraMembers.map((em) => {
                    const acc = accountMap.get(em.accountId);
                    return (
                      <div
                        key={em.accountId}
                        className="flex items-center justify-between gap-3 rounded-xl border border-slate-100 bg-slate-50/60 px-3 py-2.5 dark:border-slate-800 dark:bg-slate-800/40"
                      >
                        <div className="flex items-center gap-2.5">
                          <AccountAvatar name={acc?.alias || em.accountId} seed={acc?.email || em.accountId} size="sm" />
                          <div>
                            <p className="text-xs font-semibold">{acc?.alias || em.accountId}</p>
                            <p className="text-[11px] text-slate-400">{acc?.email}</p>
                          </div>
                        </div>
                        <div className="flex items-center gap-2">
                          <span className="rounded-full bg-slate-200/70 px-2 py-0.5 text-[11px] dark:bg-slate-700">
                            {em.role === "manager" ? "管理员" : "成员"}
                          </span>
                          <button
                            type="button"
                            onClick={() => api.removeFamilyMember(group.id, em.accountId)}
                            className="text-xs text-rose-500 hover:underline"
                          >
                            移除
                          </button>
                        </div>
                      </div>
                    );
                  })}
                </div>
              </Card>
            );
          })}
        </div>
      )}

      {showNewGroup && (
        <Modal title="新建家庭组" onClose={() => setShowNewGroup(false)}>
          <form onSubmit={handleCreateGroup} className="space-y-4 text-xs">
            <label className="block space-y-1">
              <span className="text-slate-500">家庭组名称</span>
              <input value={groupLabel} onChange={(e) => setGroupLabel(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="block space-y-1">
              <span className="text-slate-500">管理员账号（可选）</span>
              <select value={managerId} onChange={(e) => setManagerId(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950">
                <option value="">暂不指定</option>
                {snapshot.accountRows.map((r) => (
                  <option key={r.id} value={r.id}>
                    {r.account.alias || r.account.email}
                  </option>
                ))}
              </select>
            </label>
            <div className="flex justify-end gap-2">
              <button type="button" onClick={() => setShowNewGroup(false)} className="rounded-lg border border-slate-200 px-3.5 py-2 dark:border-slate-700">
                取消
              </button>
              <button type="submit" className="rounded-lg bg-blue-600 px-4 py-2 font-semibold text-white">
                创建
              </button>
            </div>
          </form>
        </Modal>
      )}

      {addingFamilyId && (
        <Modal title="添加家庭组成员" onClose={() => setAddingFamilyId(null)}>
          <form onSubmit={handleAddMember} className="space-y-4 text-xs">
            <label className="block space-y-1">
              <span className="text-slate-500">选择账号</span>
              <select value={memberAccId} onChange={(e) => setMemberAccId(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950">
                {snapshot.accountRows.map((r) => (
                  <option key={r.id} value={r.id}>
                    {r.account.alias || r.account.email} ({r.account.email})
                  </option>
                ))}
              </select>
            </label>
            <label className="block space-y-1">
              <span className="text-slate-500">角色</span>
              <select value={memberRole} onChange={(e) => setMemberRole(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950">
                <option value="member">家庭成员</option>
                <option value="manager">管理员</option>
              </select>
            </label>
            <div className="flex justify-end gap-2">
              <button type="button" onClick={() => setAddingFamilyId(null)} className="rounded-lg border border-slate-200 px-3.5 py-2 dark:border-slate-700">
                取消
              </button>
              <button type="submit" className="rounded-lg bg-blue-600 px-4 py-2 font-semibold text-white">
                添加
              </button>
            </div>
          </form>
        </Modal>
      )}
    </div>
  );
}
