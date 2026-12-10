// Used with a rendered tab or an inert, script-free background response.
function captureGooglePage(document, location, rendered, expectedEmail, expectedSource) {
  const emailPattern = /[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi;
  const size = /\d+(?:[.,]\d+)?\s*(?:[KMGT]i?B)\b/i;
  const product = /google ai (?:pro|ultra)|ai premium|google one|youtube (?:music|premium)|play pass|workspace|nest aware|fitbit premium/i;
  const price = /(?:[$¥￥€£₺₩]|USD|JPY|HKD|CNY|TWD|EUR|GBP)\s*[\d.,]+|[\d.,]+\s*(?:円|元|USD|JPY)/i;
  const role = /family (manager|member)|invitation sent|invited|家庭(?:组管理员|管理员|成员)|已邀请|已发送邀请/i;
  const ignored = 'script,style,noscript,template,[hidden],[aria-hidden="true"],[inert]';
  const visible = el => !el.closest(ignored) && (!rendered ||
    (el.getClientRects().length > 0 && getComputedStyle(el).visibility !== "hidden"));
  function text(el) {
    if (!el) return "";
    if (rendered) return el.innerText?.trim() || "";
    // Detached documents have no layout engine. Preserve row and label boundaries.
    function read(node) {
      if (node.nodeType === 3) return node.textContent;
      if (node.nodeType !== 1 || node.matches(ignored)) return "";
      const value = Array.from(node.childNodes, read).join("");
      return /^(BR|DIV|P|LI|DT|DD|TR|TD|TH|H[1-6]|ARTICLE|SECTION)$/.test(node.tagName) ? "\n" + value + "\n" : value;
    }
    return read(el).trim();
  }

  function activeEmail() {
    const emails = new Set();
    for (const el of document.querySelectorAll('a[aria-label], button[aria-label], [role="button"][aria-label]')) {
      if (!visible(el)) continue;
      const label = el.getAttribute("aria-label");
      if (!/google (account|账号|帐号|帳戶|账户)/i.test(label)) continue;
      for (const match of label.match(emailPattern) || []) emails.add(match.toLowerCase());
    }
    return emails.size === 1 ? [...emails][0] : null;
  }

  function sourceOfPage() {
    const path = location.pathname.replace(/\/u\/\d+(?=\/|$)/g, "").replace(/\/$/, "");
    const host = location.hostname;
    if ((host === "myaccount.google.com" && path === "/payments-and-subscriptions") ||
        (host === "payments.google.com" && path.endsWith("/subscriptionsandservices"))) return "subscriptions";
    if (host === "payments.google.com" && path.endsWith("/settings")) return "country";
    if (host === "play.google.com" && path === "/store/account/subscriptions") return "play";
    if (host === "one.google.com" && (path === "/storage" || path.startsWith("/storage/"))) return "storage";
    if (host === "families.google.com" && path.startsWith("/families")) return "family";
    if (host === "myaccount.google.com" && path === "/family/details") return "family";
    return null;
  }

  function cards(root, source) {
    const family = source === "family";
    const selector = 'article, li, tr, [role="listitem"], [role="row"], [data-subscription-id], [data-member-id]' +
      (family ? ', a[href*="family/"]' : "");
    const candidates = [...root.querySelectorAll(selector)].filter(el => {
      const value = text(el);
      return visible(el) && (family ? role.test(value) || value.includes("@") : product.test(value) || price.test(value));
    });
    const leaves = candidates.filter(el => !candidates.some(other => el !== other && el.contains(other)));
    return leaves.map(el => {
      const value = text(el);
      if (family) return role.test(value) && new Set(value.match(emailPattern) || []).size === 1 ? value : "";
      if (!price.test(value)) return "";
      if (product.test(value)) return value;
      // Play can list third-party subscriptions. Require an explicit card title.
      const heading = text(el.querySelector('h2,h3,h4,[role="heading"]'));
      return heading ? heading + "\n" + value : "";
    });
  }

  function labeledFields(root, source) {
    const label = source === "country" ? /^(?:country\s*\/\s*region|billing country|国家\s*\/\s*地区|國家\s*\/\s*地區)$/i :
      /^(?:Google Drive|Google 云端硬盘|Gmail|Google Photos|Google 相册|Google 相簿)$/i;
    const values = [];
    for (const node of root.querySelectorAll("span,div,dt,th,td,label,p")) {
      if (!visible(node) || !label.test(text(node))) continue;
      let row = node.closest('tr,[role="row"],li') || node.parentElement;
      if (row && text(row) === text(node) && row.parentElement) row = row.parentElement;
      const value = text(row);
      if (!value || value.length > 200 || value === text(node)) continue;
      if (source === "country" || size.test(value)) values.push(value);
    }
    return [...new Set(values)].join("\n");
  }

  function capture() {
    const source = sourceOfPage();
    if (expectedSource && source !== expectedSource) return { source, status: "retry" };
    const detectedEmail = activeEmail();
    const base = { source, pageURL: location.href, detectedEmail };
    const root = document.querySelector('main,[role="main"]') || document.body;
    if (expectedEmail && detectedEmail && expectedEmail !== detectedEmail) return { ...base, status: "identity" };
    if (!root || !source) return { ...base, status: "retry" };
    const roots = [root];
    for (const frame of rendered ? root.querySelectorAll("iframe") : []) {
      try {
        if (visible(frame) && frame.contentDocument?.body) roots.push(frame.contentDocument.body);
      } catch (_) { /* Google may isolate payment frames on a different origin. */ }
    }
    const hasLine = pattern => roots.some(section => text(section).split(/\n/).some(line => pattern.test(line.trim())));
    if (hasLine(/^(?:Verify (?:it.s you|your identity)|验证您的身份|验证是您本人)$/i)) {
      return { ...base, status: "verification" };
    }
    if (!detectedEmail) return { ...base, status: "identity" };

    let blocks;
    if (["subscriptions", "play", "family"].includes(source)) {
      blocks = roots.flatMap(section => cards(section, source));
      const empty = source === "family" ? /^(?:You(?:'re| are) not (?:in|part of) a family group|您尚未加入家庭组|你尚未加入家庭组)[.!。]?$/i :
        /^(?:No (?:active )?subscriptions|You (?:have no|don.t have any) subscriptions|暂无订阅|没有任何订阅|您没有任何订阅)[.!。]?$/i;
      if (!blocks.length && hasLine(empty)) return { ...base, status: "empty" };
    } else {
      const fields = roots.map(section => labeledFields(section, source)).filter(Boolean).join("\n");
      blocks = fields ? [fields] : [];
    }
    if (!blocks.length || blocks.some(block => !block || block.length > 4096)) return { ...base, status: "retry" };
    return { ...base, blocks, status: "imported" };
  }

  return capture();
}
