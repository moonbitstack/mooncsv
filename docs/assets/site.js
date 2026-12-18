/* Shared behaviour: theme lamp, custom scrollbar state, selection guards,
   copy slips, and a small MoonBit highlighter for the code examples. */

(function () {
  "use strict";

  var root = document.documentElement;

  /* ---------- scrollbar: hide the page thumb at the top ---------- */
  var markTop = function () {
    root.classList.toggle("at-top", window.scrollY === 0);
  };
  window.addEventListener("scroll", markTop, { passive: true });
  markTop();

  /* ---------- theme lamp ---------- */
  var THEME_KEY = "mooncsv.theme";
  var TZ_KEY = "mooncsv.tz";
  var MODES = ["system", "light", "dark", "scheduled"];
  var LABELS = {
    system: "System",
    light: "Light",
    dark: "Dark",
    scheduled: "Shift",
  };

  function readSession(key) {
    try {
      return window.sessionStorage.getItem(key);
    } catch (err) {
      return null;
    }
  }

  function writeSession(key, value) {
    try {
      window.sessionStorage.setItem(key, value);
    } catch (err) {
      /* storage can be unavailable; the control still works for this page */
    }
  }

  function browserZone() {
    try {
      return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
    } catch (err) {
      return "UTC";
    }
  }

  function validZone(zone) {
    if (!zone) return false;
    try {
      new Intl.DateTimeFormat("en-US", { timeZone: zone }).format(new Date());
      return true;
    } catch (err) {
      return false;
    }
  }

  function zoneForShift() {
    var saved = readSession(TZ_KEY);
    return validZone(saved) ? saved : browserZone();
  }

  function shiftHour(zone) {
    try {
      var parts = new Intl.DateTimeFormat("en-US", {
        timeZone: zone,
        hour: "2-digit",
        hourCycle: "h23",
      }).formatToParts(new Date());
      for (var i = 0; i < parts.length; i += 1) {
        if (parts[i].type === "hour") return parseInt(parts[i].value, 10);
      }
    } catch (err) {
      return new Date().getHours();
    }
    return new Date().getHours();
  }

  function currentMode() {
    var saved = readSession(THEME_KEY);
    return MODES.indexOf(saved) >= 0 ? saved : "system";
  }

  function resolvedTheme(mode) {
    if (mode === "light" || mode === "dark") return mode;
    if (mode === "scheduled") {
      var hour = shiftHour(zoneForShift());
      return hour >= 7 && hour < 19 ? "light" : "dark";
    }
    return window.matchMedia &&
      window.matchMedia("(prefers-color-scheme: dark)").matches
      ? "dark"
      : "light";
  }

  var mode = currentMode();

  function showTheme() {
    var resolved = resolvedTheme(mode);
    root.setAttribute("data-theme", resolved);
    root.setAttribute("data-theme-mode", mode);
    var label = document.getElementById("theme-label");
    if (label) label.textContent = LABELS[mode];
    var state = document.getElementById("theme-state");
    if (state) state.textContent = resolved === "dark" ? "Dark" : "Light";
    var triggerButton = document.getElementById("theme-trigger");
    if (triggerButton) {
      triggerButton.setAttribute(
        "title",
        "Press lamp: " + LABELS[mode] + " (" + resolved + ")"
      );
    }
    var buttons = document.querySelectorAll("[data-theme-opt]");
    for (var i = 0; i < buttons.length; i += 1) {
      var active = buttons[i].getAttribute("data-theme-opt") === mode;
      buttons[i].setAttribute("aria-pressed", active ? "true" : "false");
    }
  }

  var trigger = document.getElementById("theme-trigger");
  var panel = document.getElementById("theme-panel");
  var tzInput = document.getElementById("tz-input");
  var tzNote = document.getElementById("tz-note");
  var noteDefault = tzNote ? tzNote.textContent : "";

  function setPanel(open) {
    if (!trigger || !panel) return;
    panel.hidden = !open;
    trigger.setAttribute("aria-expanded", open ? "true" : "false");
  }

  if (trigger && panel) {
    trigger.addEventListener("click", function (event) {
      event.stopPropagation();
      setPanel(panel.hidden);
    });
    panel.addEventListener("click", function (event) {
      event.stopPropagation();
    });
    document.addEventListener("click", function () {
      setPanel(false);
    });
    document.addEventListener("keydown", function (event) {
      if (event.key === "Escape") setPanel(false);
    });
  }

  var themeButtons = document.querySelectorAll("[data-theme-opt]");
  for (var t = 0; t < themeButtons.length; t += 1) {
    themeButtons[t].addEventListener("click", function () {
      var next = this.getAttribute("data-theme-opt");
      if (MODES.indexOf(next) < 0) return;
      mode = next;
      writeSession(THEME_KEY, mode);
      showTheme();
    });
  }

  if (tzInput) {
    var savedZone = readSession(TZ_KEY);
    tzInput.value = validZone(savedZone) ? savedZone : "";
    tzInput.placeholder = browserZone();

    function applyZone() {
      var value = tzInput.value.trim();
      if (!value) {
        if (tzNote) {
          tzNote.classList.remove("bad");
          tzNote.textContent = noteDefault;
        }
        showTheme();
        return;
      }
      if (!validZone(value)) {
        if (tzNote) {
          tzNote.classList.add("bad");
          tzNote.textContent =
            "Unknown IANA time zone. Try Asia/Tokyo or America/New_York.";
        }
        return;
      }
      writeSession(TZ_KEY, value);
      if (tzNote) {
        tzNote.classList.remove("bad");
        tzNote.textContent =
          "Shift stays on this zone: " + value + " (light 07:00–19:00).";
      }
      showTheme();
    }

    tzInput.addEventListener("change", applyZone);
    tzInput.addEventListener("keydown", function (event) {
      if (event.key === "Enter") applyZone();
    });
  }

  if (window.matchMedia) {
    var media = window.matchMedia("(prefers-color-scheme: dark)");
    if (media.addEventListener) {
      media.addEventListener("change", function () {
        if (mode === "system") showTheme();
      });
    }
  }

  window.setInterval(function () {
    if (mode === "scheduled") showTheme();
  }, 30000);
  document.addEventListener("visibilitychange", function () {
    if (!document.hidden && mode === "scheduled") showTheme();
  });
  showTheme();

  /* ---------- selection and drag guards ---------- */
  var inputSelector = "input, textarea, select, [contenteditable]";

  document.addEventListener(
    "dragstart",
    function (event) {
      var target = event.target;
      if (
        target &&
        target.closest &&
        target.closest("img, svg, canvas, a")
      ) {
        event.preventDefault();
      }
    },
    true
  );

  document.addEventListener("keydown", function (event) {
    var key = event.key ? event.key.toLowerCase() : "";
    if (!(event.ctrlKey || event.metaKey) || key !== "a") return;
    var active = document.activeElement;
    if (active && active.matches && active.matches(inputSelector)) return;
    var selection = window.getSelection ? window.getSelection() : null;
    var anchor = selection && selection.anchorNode;
    var anchorElement = anchor
      ? anchor.nodeType === 1
        ? anchor
        : anchor.parentElement
      : null;
    var block = anchorElement && anchorElement.closest
      ? anchorElement.closest("pre")
      : null;
    if (!block && active && active.closest) block = active.closest("pre");
    event.preventDefault();
    if (block && selection) {
      var range = document.createRange();
      range.selectNodeContents(block);
      selection.removeAllRanges();
      selection.addRange(range);
    } else if (selection) {
      selection.removeAllRanges();
    }
  });

  /* ---------- copy buttons ---------- */
  function copyText(text, button) {
    var done = function () {
      var old = button.getAttribute("data-label") || button.textContent;
      button.setAttribute("data-label", old);
      button.textContent = "copied";
      button.classList.add("copied");
      window.setTimeout(function () {
        button.textContent = old;
        button.classList.remove("copied");
      }, 1200);
    };
    var legacyCopy = function () {
      var area = document.createElement("textarea");
      area.value = text;
      area.setAttribute("readonly", "");
      area.style.position = "fixed";
      area.style.left = "-999px";
      document.body.appendChild(area);
      area.select();
      try {
        document.execCommand("copy");
        done();
      } catch (err) {
        /* nothing else to try */
      }
      document.body.removeChild(area);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done, legacyCopy);
      return;
    }
    legacyCopy();
  }

  var copyButtons = document.querySelectorAll("[data-copy], [data-copy-slip]");
  for (var c = 0; c < copyButtons.length; c += 1) {
    copyButtons[c].addEventListener("click", function () {
      var targetId = this.getAttribute("data-copy");
      var source = targetId ? document.getElementById(targetId) : null;
      if (!source) {
        var figure = this.closest("figure");
        source = figure ? figure.querySelector("pre") : null;
      }
      if (!source) return;
      copyText(source.textContent || "", this);
    });
  }

  /* ---------- MoonBit syntax tint on code blocks ---------- */
  var KEYWORDS = {
    pub: 1,
    fn: 1,
    let: 1,
    mut: 1,
    match: 1,
    with: 1,
    type: 1,
    struct: 1,
    enum: 1,
    suberror: 1,
    impl: 1,
    test: 1,
    async: 1,
    raise: 1,
    try: 1,
    catch: 1,
    for: 1,
    in: 1,
    while: 1,
    if: 1,
    else: 1,
    return: 1,
    derive: 1,
    priv: 1,
    using: 1,
  };
  var LITERALS = { Some: 1, None: 1, true: 1, false: 1 };

  function highlight(pre) {
    if (pre.getAttribute("data-tinted") === "1") return;
    var text = pre.textContent || "";
    pre.setAttribute("data-tinted", "1");
    var frag = document.createDocumentFragment();
    var plain = "";
    var i = 0;
    var n = text.length;
    function flush() {
      if (plain) {
        frag.appendChild(document.createTextNode(plain));
        plain = "";
      }
    }
    function span(className, value) {
      flush();
      var node = document.createElement("span");
      node.className = className;
      node.textContent = value;
      frag.appendChild(node);
    }
    while (i < n) {
      var ch = text.charAt(i);
      var two = text.substr(i, 2);
      if (two === "//") {
        var end = text.indexOf("\n", i);
        if (end < 0) end = n;
        span("tok-c", text.slice(i, end));
        i = end;
        continue;
      }
      if (ch === '"' || ch === "'") {
        var quote = ch;
        var j = i + 1;
        while (j < n) {
          var cj = text.charAt(j);
          if (cj === "\\") {
            j += 2;
            continue;
          }
          if (cj === quote) {
            j += 1;
            break;
          }
          j += 1;
        }
        span("tok-s", text.slice(i, j));
        i = j;
        continue;
      }
      if (ch === "@" && /[A-Za-z_]/.test(text.charAt(i + 1))) {
        var k = i + 2;
        while (k < n && /[A-Za-z0-9_.]/.test(text.charAt(k))) k += 1;
        span("tok-t", text.slice(i, k));
        i = k;
        continue;
      }
      if (/[A-Za-z_]/.test(ch)) {
        var m = i + 1;
        while (m < n && /[A-Za-z0-9_]/.test(text.charAt(m))) m += 1;
        var word = text.slice(i, m);
        if (KEYWORDS[word]) span("tok-k", word);
        else if (LITERALS[word]) span("tok-n", word);
        else if (/^[A-Z]/.test(word)) span("tok-t", word);
        else plain += word;
        i = m;
        continue;
      }
      if (/[0-9]/.test(ch)) {
        var d = i + 1;
        while (d < n && /[0-9A-Za-z_.]/.test(text.charAt(d))) d += 1;
        span("tok-n", text.slice(i, d));
        i = d;
        continue;
      }
      plain += ch;
      i += 1;
    }
    flush();
    pre.textContent = "";
    pre.appendChild(frag);
  }

  var codeBlocks = document.querySelectorAll('pre[data-lang="moonbit"]');
  for (var b = 0; b < codeBlocks.length; b += 1) {
    if (!codeBlocks[b].hasAttribute("data-nocheck")) highlight(codeBlocks[b]);
  }

  /* ---------- reading position on the guide and API sheets ---------- */
  var spyPending = false;

  function updateSpy() {
    spyPending = false;
    var tocLinks = document.querySelectorAll(".guide-toc a[href^='#']");
    if (tocLinks.length) {
      var activeSection = null;
      for (var t = 0; t < tocLinks.length; t += 1) {
        var section = document.getElementById(tocLinks[t].hash.slice(1));
        if (section && section.getBoundingClientRect().top <= 140) {
          activeSection = tocLinks[t];
        }
      }
      for (var t2 = 0; t2 < tocLinks.length; t2 += 1) {
        if (tocLinks[t2] === activeSection) {
          tocLinks[t2].setAttribute("aria-current", "location");
        } else {
          tocLinks[t2].removeAttribute("aria-current");
        }
      }
    }
    var sideLinks = document.querySelectorAll(".api-side a[href^='#']");
    if (sideLinks.length) {
      var items = document.querySelectorAll(".api-item");
      var activeId = "";
      for (var i = 0; i < items.length; i += 1) {
        if (items[i].hidden) continue;
        if (items[i].getBoundingClientRect().top <= 150) {
          activeId = items[i].id;
        } else {
          break;
        }
      }
      var activeHref = activeId ? "#" + activeId : "";
      if (activeHref) {
        var hasLink = false;
        for (var s0 = 0; s0 < sideLinks.length; s0 += 1) {
          if (
            !sideLinks[s0].hidden &&
            sideLinks[s0].getAttribute("href") === activeHref
          ) {
            hasLink = true;
            break;
          }
        }
        if (!hasLink) {
          var activeEl = document.getElementById(activeId);
          var activeGroup =
            activeEl && activeEl.closest
              ? activeEl.closest(".api-group")
              : null;
          if (activeGroup && activeGroup.id) activeHref = "#" + activeGroup.id;
        }
      }
      for (var s = 0; s < sideLinks.length; s += 1) {
        if (
          activeHref &&
          !sideLinks[s].hidden &&
          sideLinks[s].getAttribute("href") === activeHref
        ) {
          sideLinks[s].setAttribute("aria-current", "location");
        } else {
          sideLinks[s].removeAttribute("aria-current");
        }
      }
    }
  }

  function requestSpy() {
    if (spyPending) return;
    spyPending = true;
    window.requestAnimationFrame(updateSpy);
  }

  window.addEventListener("scroll", requestSpy, { passive: true });
  window.addEventListener("resize", requestSpy);
  window.__mooncsvSpy = updateSpy;
  updateSpy();

  /* ---------- API entry filter ---------- */
  var filterInput = document.getElementById("api-filter");
  if (filterInput) {
    var apiItems = Array.prototype.slice.call(
      document.querySelectorAll(".api-item")
    );
    var apiGroups = Array.prototype.slice.call(
      document.querySelectorAll(".api-group")
    );
    var apiLinks = Array.prototype.slice.call(
      document.querySelectorAll(".api-side a[href^='#']")
    );
    var apiCount = document.getElementById("api-count");
    var apiTotal = apiItems.length;

    var applyFilter = function () {
      var query = filterInput.value.trim().toLowerCase();
      var visible = 0;
      for (var i = 0; i < apiItems.length; i += 1) {
        var haystack = apiItems[i].textContent.toLowerCase();
        var show = !query || haystack.indexOf(query) >= 0;
        apiItems[i].hidden = !show;
        if (show) visible += 1;
      }
      for (var g = 0; g < apiGroups.length; g += 1) {
        apiGroups[g].hidden = !apiGroups[g].querySelector(
          ".api-item:not([hidden])"
        );
      }
      for (var l = 0; l < apiLinks.length; l += 1) {
        var target = document.getElementById(
          apiLinks[l].getAttribute("href").slice(1)
        );
        if (target) apiLinks[l].hidden = target.hidden;
      }
      if (apiCount) {
        apiCount.textContent = query
          ? visible + " of " + apiTotal + " entries"
          : apiTotal + " entries";
        apiCount.classList.toggle("none", visible === 0);
      }
      updateSpy();
    };

    filterInput.addEventListener("input", applyFilter);
    filterInput.addEventListener("keydown", function (event) {
      if (event.key === "Escape") {
        filterInput.value = "";
        applyFilter();
        filterInput.blur();
      }
    });
    document.addEventListener("keydown", function (event) {
      var active = document.activeElement;
      if (event.key !== "/" || event.ctrlKey || event.metaKey || event.altKey) {
        return;
      }
      if (active && active.matches && active.matches(inputSelector)) return;
      event.preventDefault();
      filterInput.focus();
    });
    applyFilter();
  }
})();
