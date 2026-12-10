import crypto from "node:crypto";
import type { HubDatabase } from "../db/database.js";
import { METRIC_KEY_DRIVE_QUOTA, METRIC_KEY_GOOGLE_ONE_BREAKDOWN } from "./reconciler.js";

const GB = 1_073_741_824;
const TB = 1_099_511_627_776;

export class DemoFixtures {
  public static load(hubDb: HubDatabase): void {
    DemoFixtures.clear(hubDb);
    const now = new Date();
    const daysFromNow = (d: number) => new Date(now.getTime() + d * 86_400_000).toISOString();
    const daysAgo = (d: number) => new Date(now.getTime() - d * 86_400_000).toISOString();
    const nowIso = now.toISOString();

    const id1 = "demo-acc-01";
    const id2 = "demo-acc-02";
    const id3 = "demo-acc-03";
    const id4 = "demo-acc-04";
    const famA = "demo-fam-a";
    const poolA = "demo-pool-a";

    hubDb.transaction(() => {
      const db = hubDb.db;

      const insertAcc = db.prepare(`
        INSERT INTO accounts (
          id, google_sub, email, alias, tags_json, notes, payments_country, play_country,
          ai_plan_tier, ai_plan_role, ai_credits_info, session_status, session_last_verified_at,
          is_verified, status, is_demo, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, 'active', 1, ?, ?)
      `);

      insertAcc.run(
        id1, "103800000000000001", "alex.main@demo.example", "主号 · 美区 Ultra",
        JSON.stringify(["主力", "AI", "家庭管理员"]), "家庭组 A 管理员，含 Google AI Ultra 30 TB",
        "美国", "美国", "Google AI Ultra", "payer", "25,000 AI Credits / 月",
        "active", nowIso, daysAgo(45), nowIso
      );
      insertAcc.run(
        id2, "116800000000000002", "alex.jp@demo.example", "日区 · GCP & AI Pro",
        JSON.stringify(["云开发", "日区"]), "承载主 GCP 项目与日区 YouTube",
        "日本", "日本", "Google AI Pro", "payer", "1,000 AI Credits / 月",
        "active", nowIso, daysAgo(35), nowIso
      );
      insertAcc.run(
        id3, "129900000000000003", "alex.hk@demo.example", "港区 · 家庭共享成员",
        JSON.stringify(["家庭成员", "备用"]), "共享家庭组 A 的 30 TB Google One 存储池",
        "香港", "香港", "Google AI Ultra", "shared", "通过家庭组共享存储",
        "active", nowIso, daysAgo(25), nowIso
      );
      insertAcc.run(
        id4, "141100000000000004", "alex.archive@demo.example", "归档号 · 需重验证",
        JSON.stringify(["归档"]), "演示会话过期保底展示",
        "新加坡", "新加坡", "", "free", "",
        "auth_required", daysAgo(12), daysAgo(60), nowIso
      );

      // Connections
      const insertConn = db.prepare(`
        INSERT INTO connections (id, account_id, provider, granted_scopes_json, status, last_error_code, last_ok_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      `);
      insertConn.run("demo-conn-1", id1, "chrome_session", '["browser_session"]', "ok", null, nowIso, nowIso);
      insertConn.run("demo-conn-2", id2, "chrome_session", '["browser_session"]', "ok", null, nowIso, nowIso);
      insertConn.run("demo-conn-3", id3, "chrome_session", '["browser_session"]', "ok", null, nowIso, nowIso);
      insertConn.run("demo-conn-4", id4, "chrome_session", '["browser_session"]', "auth_required", "session_expired", daysAgo(12), nowIso);

      // Family Group A + Directory + Shared Storage Pool
      db.prepare(`INSERT INTO family_groups (id, manager_account_id, label, notes, updated_at) VALUES (?, ?, '家庭组 A（美区 Ultra）', '自动关联共享存储池', ?)`).run(famA, id1, nowIso);
      db.prepare(`INSERT INTO family_members (family_id, account_id, role, status, joined_at) VALUES (?, ?, 'manager', 'active', ?)`).run(famA, id1, daysAgo(40));
      db.prepare(`INSERT INTO family_members (family_id, account_id, role, status, joined_at) VALUES (?, ?, 'member', 'active', ?)`).run(famA, id3, daysAgo(20));

      const insertDir = db.prepare(`
        INSERT INTO family_directory_members (id, family_id, linked_account_id, member_email, member_name, role, status, storage_used_bytes, source, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'chrome_session', ?)
      `);
      insertDir.run("demo-dir-1", famA, id1, "alex.main@demo.example", "Alex (主号)", "manager", "active", Math.round(1420 * GB), nowIso);
      insertDir.run("demo-dir-2", famA, id3, "alex.hk@demo.example", "Alex HK", "member", "active", Math.round(186 * GB), nowIso);
      insertDir.run("demo-dir-3", famA, null, "family.partner@demo.example", "Partner", "member", "active", Math.round(312 * GB), nowIso);

      db.prepare(`
        INSERT INTO resource_pools (id, provider, resource_type, external_id, owner_account_id, sharing_scope, label, capacity_bytes, created_at, updated_at)
        VALUES (?, 'google_one', 'storage', 'demo-family-pool', ?, 'shared_pool', '家庭组 A · 30 TB 共享存储池', ?, ?, ?)
      `).run(poolA, id1, 30 * TB, daysAgo(40), nowIso);

      db.prepare(`INSERT INTO entitlements (id, account_id, pool_id, product, sharing_scope, confirmed_by_user, updated_at) VALUES (?, ?, ?, 'google_one_storage', 'shared_pool', 1, ?)`).run("demo-ent-1", id1, poolA, nowIso);
      db.prepare(`INSERT INTO entitlements (id, account_id, pool_id, product, sharing_scope, confirmed_by_user, updated_at) VALUES (?, ?, ?, 'google_one_storage', 'shared_pool', 1, ?)`).run("demo-ent-3", id3, poolA, nowIso);

      // Metrics (Drive Quota + Google One Breakdown + History)
      const saveQuota = (accId: string, limit: number, used: number, drive: number, gmail: number, photos: number, status: string, famUsage: Array<{ memberName: string; memberEmail: string; usedBytes: number }> = []) => {
        const qJson = JSON.stringify({ limitBytes: limit, usageBytes: used, usageInDriveBytes: drive, usageInDriveTrashBytes: Math.round(1.2 * GB) });
        const bJson = JSON.stringify({
          totalLimitBytes: limit,
          totalUsedBytes: used,
          driveBytes: drive,
          gmailBytes: gmail,
          photosBytes: photos,
          otherBytes: Math.max(0, used - drive - gmail - photos),
          familyMembersUsage: famUsage,
          isFamilyShared: famUsage.length > 0,
        });
        db.prepare(`
          INSERT INTO metric_latest (account_id, resource_type, resource_id, metric_key, last_ok_value_json, unit, last_ok_source, last_ok_at, last_sync_status, last_sync_at, sharing_scope)
          VALUES (?, 'account', ?, ?, ?, 'bytes', 'chrome_session', ?, ?, ?, ?)
        `).run(accId, accId, METRIC_KEY_DRIVE_QUOTA, qJson, nowIso, status, nowIso, famUsage.length > 0 ? "shared_pool" : "individual");
        db.prepare(`
          INSERT INTO metric_latest (account_id, resource_type, resource_id, metric_key, last_ok_value_json, unit, last_ok_source, last_ok_at, last_sync_status, last_sync_at, sharing_scope)
          VALUES (?, 'account', ?, ?, ?, 'bytes', 'chrome_session', ?, ?, ?, ?)
        `).run(accId, accId, METRIC_KEY_GOOGLE_ONE_BREAKDOWN, bJson, nowIso, status, nowIso, famUsage.length > 0 ? "shared_pool" : "individual");

        // 7-point trend history
        for (let i = 6; i >= 0; i--) {
          const factor = 1 - i * 0.035;
          const hq = JSON.stringify({
            limitBytes: limit,
            usageBytes: Math.round(used * factor),
            usageInDriveBytes: Math.round(drive * factor),
            usageInDriveTrashBytes: Math.round(1.2 * GB),
          });
          db.prepare(`
            INSERT INTO metric_snapshots (id, account_id, resource_type, resource_id, metric_key, value_json, unit, source, status, observed_at)
            VALUES (?, ?, 'account', ?, ?, ?, 'bytes', 'chrome_session', 'ok', ?)
          `).run(crypto.randomUUID(), accId, accId, METRIC_KEY_DRIVE_QUOTA, hq, daysAgo(i * 5));
        }
      };

      saveQuota(id1, 30 * TB, Math.round(1918 * GB), Math.round(1080 * GB), Math.round(115 * GB), Math.round(723 * GB), "ok", [
        { memberName: "Alex (主号)", memberEmail: "alex.main@demo.example", usedBytes: Math.round(1420 * GB) },
        { memberName: "Alex HK", memberEmail: "alex.hk@demo.example", usedBytes: Math.round(186 * GB) },
        { memberName: "Partner", memberEmail: "family.partner@demo.example", usedBytes: Math.round(312 * GB) },
      ]);
      saveQuota(id2, 2 * TB, Math.round(1690 * GB), Math.round(1210 * GB), Math.round(180 * GB), Math.round(300 * GB), "ok");
      saveQuota(id3, 30 * TB, Math.round(1918 * GB), Math.round(92 * GB), Math.round(24 * GB), Math.round(70 * GB), "ok");
      saveQuota(id4, 15 * GB, Math.round(13.8 * GB), Math.round(6.2 * GB), Math.round(4.1 * GB), Math.round(3.5 * GB), "auth_required");

      // Multi-currency Subscriptions (USD, JPY, HKD)
      const insertSub = db.prepare(`
        INSERT INTO subscriptions (
          id, payer_account_id, product, plan_name, channel, billing_cycle,
          regular_amount_minor, promo_amount_minor, promo_ends_at, currency,
          renewal_at, status, beneficiary_scope, source, notes, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, 'chrome_session', ?, ?)
      `);
      insertSub.run("demo-sub-1", id1, "Google AI Ultra", "30 TB 家庭共享", "Google", "monthly", 24999, 12499, daysFromNow(5), "USD", daysFromNow(5), "family_shared", "首 3 个月半价优惠", nowIso);
      insertSub.run("demo-sub-2", id2, "Google AI Pro", "2 TB", "Google", "monthly", 2900, null, null, "JPY", daysFromNow(11), "individual", "", nowIso);
      insertSub.run("demo-sub-3", id2, "YouTube Premium", "个人方案", "YouTube", "monthly", 1280, null, null, "JPY", daysFromNow(3), "individual", "", nowIso);
      insertSub.run("demo-sub-4", id3, "Google Play Pass", "年付方案", "Google Play", "yearly", 23800, null, null, "HKD", daysFromNow(85), "individual", "", nowIso);

      // GCP Billing, Projects, Resources (including idle disk & IP!), Credits
      db.prepare(`
        INSERT INTO gcp_billing_accounts (billing_account_id, display_name, currency, open, estimated_month_spend_minor, source, updated_at)
        VALUES ('01A2B3-C4D5E6-F78901', '日区主结算账号', 'USD', 1, 4280, 'chrome_session', ?)
      `).run(nowIso);
      db.prepare(`
        INSERT INTO gcp_projects (project_number, project_id, display_name, billing_account_id, lifecycle_state, source, updated_at)
        VALUES ('778899001122', 'demo-ai-inference-prod', 'AI Inference Prod', '01A2B3-C4D5E6-F78901', 'ACTIVE', 'chrome_session', ?),
               ('778899003344', 'demo-sandbox-lab', 'Sandbox Lab', '01A2B3-C4D5E6-F78901', 'ACTIVE', 'chrome_session', ?)
      `).run(nowIso, nowIso);
      db.prepare(`
        INSERT INTO account_resources (account_id, resource_type, resource_id, access_role, last_seen_at)
        VALUES (?, 'gcp_billing_account', '01A2B3-C4D5E6-F78901', 'owner', ?),
               (?, 'gcp_project', '778899001122', 'owner', ?),
               (?, 'gcp_project', '778899003344', 'owner', ?),
               (?, 'gcp_project', '778899001122', 'viewer', ?)
      `).run(id2, nowIso, id2, nowIso, id2, nowIso, id1, nowIso);

      db.prepare(`
        INSERT INTO gcp_resources (id, project_number, resource_type, external_name, zone_or_region, status, attached_to, is_idle_candidate, observed_at)
        VALUES ('demo-res-1', '778899001122', 'gpu', 'l4-inference-node-1', 'asia-northeast1-a', 'RUNNING', NULL, 0, ?),
               ('demo-res-2', '778899001122', 'disk', 'orphan-data-disk-200g', 'asia-northeast1-a', 'READY', NULL, 1, ?),
               ('demo-res-3', '778899003344', 'static_ip', 'unused-nat-ip (34.84.x.x)', 'asia-northeast1', 'RESERVED', NULL, 1, ?)
      `).run(nowIso, nowIso, nowIso);

      db.prepare(`
        INSERT INTO gcp_credits (id, account_id, billing_account_id, label, original_amount_minor, remaining_amount_minor, currency, expires_at, scope_note, source, updated_at)
        VALUES ('demo-cred-1', ?, '01A2B3-C4D5E6-F78901', 'GCP 免费试用赠金', 30000, 18650, 'USD', ?, '自动从 GCP Billing 控制台提取', 'chrome_session', ?)
      `).run(id2, daysFromNow(6), nowIso);
    });
  }

  public static clear(hubDb: HubDatabase): void {
    hubDb.transaction(() => {
      const db = hubDb.db;
      db.prepare("DELETE FROM accounts WHERE is_demo = 1").run();
      db.prepare("DELETE FROM family_groups WHERE id LIKE 'demo-%'").run();
      db.prepare("DELETE FROM resource_pools WHERE id LIKE 'demo-%'").run();
      db.prepare("DELETE FROM gcp_credits WHERE id LIKE 'demo-%'").run();
      db.prepare("DELETE FROM gcp_resources WHERE id LIKE 'demo-%'").run();
      db.prepare("DELETE FROM gcp_projects WHERE project_id LIKE 'demo-%'").run();
      db.prepare("DELETE FROM gcp_billing_accounts WHERE billing_account_id = '01A2B3-C4D5E6-F78901'").run();
      db.prepare("DELETE FROM alert_events WHERE event_key LIKE '%demo-%'").run();
    });
  }
}
