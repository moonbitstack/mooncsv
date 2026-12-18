/* The live printer: every parse, rewrite and chunk check on the page calls
   mooncsv compiled to JavaScript (engine/mooncsv.js). No CSV logic lives here. */

(function () {
  "use strict";

  var enginePromise = null;

  function loadEngine() {
    if (!enginePromise) {
      var url = new URL("engine/mooncsv.js", document.baseURI).href;
      enginePromise = import(url);
    }
    return enginePromise;
  }

  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function byteLength(text) {
    try {
      return new TextEncoder().encode(text).length;
    } catch (err) {
      return text.length;
    }
  }

  function engineNotice(container, reason) {
    var box = el("div", "engine-error");
    var head = el("b", "", "The engine did not load. ");
    box.appendChild(head);
    box.appendChild(
      document.createTextNode(
        "Build it with `moon build --target js --release src/examples/browser` " +
          "and copy the bundle to docs/engine/mooncsv.js, or serve the built site. " +
          (reason ? "(" + reason + ")" : "")
      )
    );
    container.textContent = "";
    container.appendChild(box);
  }

  function columnLetter(index) {
    var n = index;
    var out = "";
    do {
      out = String.fromCharCode(65 + (n % 26)) + out;
      n = Math.floor(n / 26) - 1;
    } while (n >= 0);
    return out;
  }

  var JAM_NOTES = {
    UnterminatedQuote:
      "A quoted field reached the end of the tape without its closing quote.",
    BareQuote:
      "A quote turned up inside or right after an unquoted field. Wrap the field in quotes and double the inner quotes, or trim surrounding space.",
    ArityMismatch:
      "This row has a different number of fields than the first record. Fix the row or switch off Strict arity for ragged rows.",
    InvalidUtf8:
      "A field is not valid UTF-8. The bytes were read; decoding to text stopped at the named field.",
    InvalidDialect:
      "The dialect settings conflict or a guard is not positive. Check delimiter, quote, escape, comment and limits.",
    Exceeded:
      "A live guard stopped the tape before buffering past its cap. Raise the limit or shorten the input.",
  };

  function defaultOptions() {
    return {
      preset: "csv",
      delimiter: ",",
      quote: '"',
      escape: "",
      comment: "",
      double_quote: true,
      trim_whitespace: false,
      flexible_arity: false,
      has_header: true,
      quote_style: "necessary",
      terminator: "lf",
      max_field_bytes: 16777216,
      max_record_bytes: 67108864,
      max_fields: 65536,
    };
  }

  function renderJam(container, error, source) {
    var jam = el("div", "jam");
    var codeLine = el("div", "jam-code");
    codeLine.appendChild(document.createTextNode(error.code || "Refused"));
    if (error.kind) {
      codeLine.appendChild(document.createTextNode(" · " + error.kind));
    }
    var loc = [];
    if (error.line !== undefined) loc.push("line " + error.line);
    if (error.col !== undefined) loc.push("column " + error.col);
    if (error.field !== undefined) loc.push("field " + error.field);
    if (error.expected !== undefined) {
      loc.push("expected " + error.expected + " fields, got " + error.got);
    }
    if (error.limit !== undefined) {
      loc.push("limit " + error.limit + ", got " + error.got);
    }
    if (loc.length) {
      codeLine.appendChild(el("span", "jam-loc", loc.join(" · ")));
    }
    jam.appendChild(codeLine);

    if (error.line !== undefined && source) {
      var lines = source.split(/\r\n|\n|\r/);
      var lineText = lines[error.line - 1];
      if (lineText !== undefined) {
        var shown = lineText.replace(/\t/g, "  ");
        var col =
          error.col !== undefined && error.col !== null
            ? error.col
            : error.field !== undefined && error.field !== null
              ? 0
              : -1;
        var excerpt;
        if (col > 0) {
          var caretAt = Math.min(col - 1, shown.length);
          excerpt =
            shown +
            "\n" +
            " ".repeat(Math.max(0, caretAt)) +
            "^";
        } else {
          excerpt = shown;
        }
        jam.appendChild(el("pre", "jam-excerpt", excerpt));
      }
    }
    if (error.message) {
      jam.appendChild(el("p", "jam-message", error.message));
    }
    var note = JAM_NOTES[error.code];
    if (note) jam.appendChild(el("p", "jam-note", note));
    container.appendChild(jam);
  }

  function buildTable(result, options) {
    var wrap = el("div", "table-wrap scroll");
    var table = el("table", "printout");
    var columns = result.stats.columns;
    table.style.setProperty("--cols", String(columns));
    var header = result.headers ? result.headers.fields : [];
    var types = result.types || [];

    var meta = el("div", "printout-meta");
    var metaItems = [];
    metaItems.push(
      ["header", result.headers ? "line " + result.headers.line : "none"],
      ["rows", String(result.rows.length)],
      ["bytes", String(result.stats.bytes)],
      ["fields", String(result.stats.fields)]
    );
    for (var m = 0; m < metaItems.length; m += 1) {
      var item = el("span");
      item.appendChild(el("b", "", metaItems[m][0]));
      item.appendChild(document.createTextNode(" " + metaItems[m][1]));
      meta.appendChild(item);
    }
    wrap.appendChild(meta);

    var thead = el("thead");
    var headRow = el("tr");
    headRow.appendChild(el("th", "row-no", ""));
    for (var c = 0; c < columns; c += 1) {
      var th = el("th");
      th.scope = "col";
      var letter = columnLetter(c);
      var name = c < header.length ? header[c] : "Column " + letter;
      th.appendChild(el("span", "col-name", name === "" ? "Column " + letter : name));
      th.appendChild(el("span", "col-letter", "COL " + letter));
      var type = types[c] || "text";
      var chip = el("span", "type-chip", type);
      chip.setAttribute("data-type", type);
      chip.title = "Type probed from the parsed fields";
      th.appendChild(chip);
      headRow.appendChild(th);
    }
    thead.appendChild(headRow);
    table.appendChild(thead);

    var tbody = el("tbody");
    if (!result.rows.length) {
      var emptyRow = el("tr");
      var emptyCell = el("td", "empty-note", "No data records printed.");
      emptyCell.colSpan = columns + 1;
      emptyRow.appendChild(emptyCell);
      tbody.appendChild(emptyRow);
    }
    for (var r = 0; r < result.rows.length; r += 1) {
      var row = result.rows[r];
      var tr = el("tr");
      var lineCell = el("td", "row-no", row.line);
      lineCell.title = "Record starts on source line " + row.line;
      tr.appendChild(lineCell);
      for (var f = 0; f < columns; f += 1) {
        var td = el("td");
        var value = f < row.fields.length ? row.fields[f] : "";
        if (value === "") {
          var empty = el("span", "cell-empty", "—");
          empty.title = "Empty field";
          td.appendChild(empty);
        } else {
          td.appendChild(el("span", "cell-value", value));
        }
        if (options && options.spans) {
          var span = f < row.spans.length ? row.spans[f] : [0, 0];
          var start = span[0];
          var end = start + span[1];
          var spanTag = el("span", "span-tag", "[" + start + ".." + end + ")");
          spanTag.title = "Byte offsets inside the packed record payload";
          td.appendChild(spanTag);
        }
        tr.appendChild(td);
      }
      tbody.appendChild(tr);
    }
    table.appendChild(tbody);
    wrap.appendChild(table);
    return wrap;
  }

  function renderResult(container, result, source, options, stateSink, summarySink) {
    var scrollTop = container.scrollTop;
    var scrollLeft = container.scrollLeft;
    var oldWrap = container.querySelector(".table-wrap");
    var wrapLeft = oldWrap ? oldWrap.scrollLeft : 0;
    container.textContent = "";
    if (result.ok) {
      if (stateSink) stateSink("ok");
      container.appendChild(buildTable(result, options));
      if (summarySink) {
        summarySink(
          result.stats.rows +
            " rows · " +
            result.stats.fields +
            " fields · " +
            result.stats.columns +
            " cols · " +
            result.stats.bytes +
            " B"
        );
      }
    } else {
      if (stateSink) stateSink("error");
      renderJam(container, result.error, source);
      if (summarySink) {
        var at =
          result.error.line !== undefined
            ? "line " + result.error.line
            : "refused";
        summarySink(result.error.code + " · " + at);
      }
    }
    container.scrollTop = scrollTop;
    container.scrollLeft = scrollLeft;
    var newWrap = container.querySelector(".table-wrap");
    if (newWrap) newWrap.scrollLeft = wrapLeft;
  }

  /* ---------- home specimen ---------- */

  function initMini() {
    var printer = document.getElementById("mini-printer");
    if (!printer) return;
    var source = printer.querySelector('[data-role="source"]');
    var out = printer.querySelector('[data-role="printout"]');
    var summary = printer.querySelector('[data-role="summary"]');
    var status = printer.querySelector('[data-role="status"]');
    var cursor = printer.querySelector('[data-role="cursor"]');
    var toggle = printer.querySelector('[data-role="sample-toggle"]');
    var clean = source.value;
    var broken = 'id,name\n1,Ada\n2,Grace "Hopper"\n';
    var showingBroken = false;
    var miniOptions = defaultOptions();

    function setState(state) {
      printer.setAttribute("data-state", state);
      if (status) status.textContent = state === "error" ? "paper jam" : "engine live";
    }

    function showCursor() {
      if (!cursor) return;
      var before = source.value.slice(0, source.selectionStart || 0);
      var lines = before.split("\n");
      cursor.textContent =
        "LN " + lines.length + " · COL " + (lines[lines.length - 1].length + 1);
    }

    function update() {
      showCursor();
      loadEngine().then(
        function (engine) {
          var result;
          try {
            result = JSON.parse(
              engine.parse(source.value, JSON.stringify(miniOptions))
            );
          } catch (err) {
            engineNotice(out, String(err));
            return;
          }
          renderResult(out, result, source.value, { spans: false }, setState, function (text) {
            if (summary) summary.textContent = text;
          });
        },
        function (err) {
          setState("error");
          if (summary) summary.textContent = "engine missing";
          engineNotice(out, String(err));
        }
      );
    }

    source.addEventListener("input", update);
    source.addEventListener("keyup", showCursor);
    source.addEventListener("click", showCursor);
    source.addEventListener("select", showCursor);
    if (toggle) {
      toggle.addEventListener("click", function () {
        showingBroken = !showingBroken;
        source.value = showingBroken ? broken : clean;
        toggle.textContent = showingBroken ? "restore clean tape" : "break a quote";
        update();
      });
    }
    update();
  }

  /* ---------- workbench ---------- */

  var PRESETS = {
    csv: {
      delimiter: ",",
      quote: '"',
      escape: "",
      comment: "",
      doubleQuote: true,
      trim: false,
      strict: true,
      header: true,
      writeTerm: "lf",
    },
    tsv: {
      delimiter: "\\t",
      quote: '"',
      escape: "",
      comment: "",
      doubleQuote: true,
      trim: false,
      strict: true,
      header: true,
      writeTerm: "lf",
    },
    excel: {
      delimiter: ",",
      quote: '"',
      escape: "",
      comment: "",
      doubleQuote: true,
      trim: false,
      strict: true,
      header: true,
      writeTerm: "crlf",
    },
    unix: {
      delimiter: ",",
      quote: '"',
      escape: "\\",
      comment: "",
      doubleQuote: true,
      trim: false,
      strict: false,
      header: true,
      writeTerm: "lf",
    },
  };

  var SAMPLES = {
    people:
      'id,name,joined,score,active\n' +
      '1,"Ada, Lovelace",2026-03-14,98.5,true\n' +
      '2,"Grace ""Hopper""",2026-01-08,97.0,true\n' +
      '3,"Line\nbreak",2026-11-02,88.25,false\n',
    ragged:
      "id,name\n" +
      "1,Ada\n" +
      "2,Grace,extra\n" +
      "3,Alan\n",
    quote:
      "id,name\n" +
      "1,Ada\n" +
      "2,Grace \"Hopper\"\n",
    guard:
      "id,note\n" +
      "1,this field runs past the guard\n" +
      "2,short\n",
  };

  function initWorkbench() {
    var rootBox = document.getElementById("workbench");
    if (!rootBox) return;

    var source = document.getElementById("source");
    var gutter = rootBox.querySelector('[data-role="gutter"]');
    var printout = rootBox.querySelector('[data-role="printout"]');
    var summary = rootBox.querySelector('[data-role="summary"]');
    var pressColumn = printout.closest(".press-column");
    var spansToggle = document.getElementById("toggle-spans");
    var presetButtons = rootBox.querySelectorAll("[data-preset]");
    var sampleButtons = rootBox.querySelectorAll("[data-sample]");

    var inputs = {
      delimiter: document.getElementById("opt-delimiter"),
      quote: document.getElementById("opt-quote"),
      escape: document.getElementById("opt-escape"),
      comment: document.getElementById("opt-comment"),
      header: document.getElementById("opt-header"),
      doubleQuote: document.getElementById("opt-double-quote"),
      trim: document.getElementById("opt-trim"),
      strict: document.getElementById("opt-strict"),
      maxField: document.getElementById("opt-max-field"),
      maxRecord: document.getElementById("opt-max-record"),
      maxFields: document.getElementById("opt-max-fields"),
    };
    var sourceCount = rootBox.querySelector('[data-role="source-count"]');
    var chunkSize = document.getElementById("chunk-size");
    var chunkResult = rootBox.querySelector('[data-role="chunk-result"]');
    var chunkPulse = rootBox.querySelector('[data-role="chunk-pulse"]');
    var writeQuote = document.getElementById("write-quote");
    var writeTerm = document.getElementById("write-term");
    var rewriteOut = rootBox.querySelector('[data-role="rewrite-out"]');
    var rewriteMeta = rootBox.querySelector('[data-role="rewrite-meta"]');

    var activePreset = "csv";
    var spans = spansToggle ? spansToggle.checked : true;

    function decodeChar(raw) {
      if (raw === "\\t") return "\t";
      if (raw === "\\n") return "\n";
      if (raw === "\\r") return "\r";
      if (raw === "\\\\") return "\\";
      return raw;
    }

    function intValue(input, fallback) {
      var n = parseInt(input.value, 10);
      return isFinite(n) ? n : fallback;
    }

    function readOptions() {
      return {
        preset: activePreset,
        delimiter: decodeChar(inputs.delimiter.value),
        quote: decodeChar(inputs.quote.value),
        escape: decodeChar(inputs.escape.value),
        comment: decodeChar(inputs.comment.value),
        double_quote: inputs.doubleQuote.checked,
        trim_whitespace: inputs.trim.checked,
        flexible_arity: !inputs.strict.checked,
        has_header: inputs.header.checked,
        quote_style: "necessary",
        terminator: "lf",
        max_field_bytes: intValue(inputs.maxField, 16777216),
        max_record_bytes: intValue(inputs.maxRecord, 67108864),
        max_fields: intValue(inputs.maxFields, 65536),
      };
    }

    function syncGutter() {
      var lines = source.value.split("\n");
      if (gutter) {
        gutter.textContent = "";
        for (var i = 0; i < lines.length; i += 1) {
          var mark = document.createElement("span");
          mark.className = "gline";
          mark.textContent = String(i + 1);
          gutter.appendChild(mark);
        }
        gutter.scrollTop = source.scrollTop;
      }
      if (sourceCount) {
        sourceCount.textContent =
          lines.length +
          (lines.length === 1 ? " line" : " lines") +
          " · " +
          byteLength(source.value) +
          " B";
      }
    }

    function markGutterError(errorLine) {
      if (!gutter) return;
      var marks = gutter.children;
      for (var i = 0; i < marks.length; i += 1) {
        marks[i].classList.toggle("jam-line", errorLine === i + 1);
      }
    }

    function updateChunk(engine, optionsJson) {
      if (!chunkResult) return;
      chunkResult.textContent = "";
      if (chunkPulse) chunkPulse.textContent = "";
      var size = intValue(chunkSize, 1);
      var data;
      try {
        data = JSON.parse(engine.chunked(source.value, optionsJson, size));
      } catch (err) {
        chunkResult.textContent = String(err);
        return;
      }
      if (!data.ok) {
        chunkResult.appendChild(el("span", "bad", data.error.code));
        chunkResult.appendChild(
          document.createTextNode(
            " · " + (data.error.message || "stream refused")
          )
        );
        return;
      }
      chunkResult.appendChild(
        document.createTextNode(data.chunks + " chunks · " + data.rows + " rows · ")
      );
      var verdict = el(
        "span",
        data.identical ? "ok" : "bad",
        data.identical ? "identical to whole slice" : "DIFFERS from whole slice"
      );
      chunkResult.appendChild(verdict);
      if (chunkPulse && data.emissions && data.emissions.length) {
        var buckets = Math.min(data.emissions.length, 120);
        var bucketHits = [];
        var maxHits = 1;
        for (var b = 0; b < buckets; b += 1) {
          var from = Math.floor((b * data.emissions.length) / buckets);
          var to = Math.floor(((b + 1) * data.emissions.length) / buckets);
          var hits = 0;
          for (var k = from; k < to; k += 1) hits += data.emissions[k];
          bucketHits.push(hits);
          if (hits > maxHits) maxHits = hits;
        }
        for (var b2 = 0; b2 < bucketHits.length; b2 += 1) {
          var count = bucketHits[b2];
          var bar = el("span", count > 0 ? "hit" : "");
          bar.style.height =
            count > 0
              ? Math.round(7 + (count / maxHits) * 22) + "px"
              : "3px";
          bar.title =
            count + " record" + (count === 1 ? "" : "s") + " completed";
          chunkPulse.appendChild(bar);
        }
      }
    }

    function updateRewrite(engine, optionsJson) {
      if (!rewriteOut) return;
      var writeOptions = JSON.stringify({
        quote_style: writeQuote.value,
        terminator: writeTerm.value,
      });
      var data;
      try {
        data = JSON.parse(
          engine.rewrite(source.value, optionsJson, writeOptions)
        );
      } catch (err) {
        rewriteOut.textContent = String(err);
        if (rewriteMeta) {
          rewriteMeta.classList.add("bad");
          rewriteMeta.textContent = "refused · engine error";
        }
        return;
      }
      if (data.ok) {
        rewriteOut.textContent = data.text;
        if (rewriteMeta) {
          rewriteMeta.classList.remove("bad");
          rewriteMeta.textContent =
            byteLength(data.text) +
            " bytes · " +
            (writeTerm.value === "crlf" ? "CRLF" : "LF") +
            " ending · " +
            writeQuote.value;
        }
      } else {
        rewriteOut.textContent =
          (data.error.code || "Refused") + ": " + (data.error.message || "");
        if (rewriteMeta) {
          rewriteMeta.classList.add("bad");
          rewriteMeta.textContent =
            "refused · " + (data.error.code || "error");
        }
      }
    }

    function update() {
      syncGutter();
      markGutterError(null);
      loadEngine().then(
        function (engine) {
          var options = readOptions();
          var optionsJson = JSON.stringify(options);
          var result;
          try {
            result = JSON.parse(engine.parse(source.value, optionsJson));
          } catch (err) {
            engineNotice(printout, String(err));
            return;
          }
          var stateSink = function (state) {
            if (pressColumn) pressColumn.setAttribute("data-state", state);
          };
          renderResult(
            printout,
            result,
            source.value,
            { spans: true },
            stateSink,
            function (text) {
              if (summary) summary.textContent = text;
            }
          );
          markGutterError(result.ok ? null : result.error.line || null);
          updateChunk(engine, optionsJson);
          updateRewrite(engine, optionsJson);
        },
        function (err) {
          if (summary) summary.textContent = "engine missing";
          engineNotice(printout, String(err));
          if (chunkResult) chunkResult.textContent = "engine missing";
          if (rewriteOut) rewriteOut.textContent = "engine missing";
          if (rewriteMeta) {
            rewriteMeta.classList.add("bad");
            rewriteMeta.textContent = "engine missing";
          }
        }
      );
    }

    function setPresetPressed(name) {
      for (var i = 0; i < presetButtons.length; i += 1) {
        presetButtons[i].setAttribute(
          "aria-pressed",
          presetButtons[i].getAttribute("data-preset") === name ? "true" : "false"
        );
      }
    }

    function setSamplePressed(name) {
      for (var i = 0; i < sampleButtons.length; i += 1) {
        sampleButtons[i].setAttribute(
          "aria-pressed",
          sampleButtons[i].getAttribute("data-sample") === name
            ? "true"
            : "false"
        );
      }
    }

    function applyPreset(name) {
      var preset = PRESETS[name];
      if (!preset) return;
      activePreset = name;
      inputs.delimiter.value = preset.delimiter;
      inputs.quote.value = preset.quote;
      inputs.escape.value = preset.escape;
      inputs.comment.value = preset.comment;
      inputs.doubleQuote.checked = preset.doubleQuote;
      inputs.trim.checked = preset.trim;
      inputs.strict.checked = preset.strict;
      inputs.header.checked = preset.header;
      writeTerm.value = preset.writeTerm;
      setPresetPressed(name);
    }

    function resetGuards() {
      inputs.maxField.value = "16777216";
      inputs.maxRecord.value = "67108864";
      inputs.maxFields.value = "65536";
    }

    function applySample(name) {
      if (!SAMPLES[name]) return;
      source.value = SAMPLES[name];
      applyPreset("csv");
      writeQuote.value = "necessary";
      resetGuards();
      if (name === "guard") {
        inputs.maxField.value = "12";
        inputs.maxRecord.value = "48";
        inputs.maxFields.value = "4";
      }
      setSamplePressed(name);
      update();
    }

    for (var p = 0; p < presetButtons.length; p += 1) {
      presetButtons[p].addEventListener("click", function () {
        applyPreset(this.getAttribute("data-preset"));
        update();
      });
    }
    for (var s = 0; s < sampleButtons.length; s += 1) {
      sampleButtons[s].addEventListener("click", function () {
        applySample(this.getAttribute("data-sample"));
      });
    }

    function onControlChange(event) {
      var target = event.target;
      if (target === spansToggle) return;
      if (target === source) {
        setSamplePressed(null);
      } else if (
        target === inputs.delimiter ||
        target === inputs.quote ||
        target === inputs.escape ||
        target === inputs.comment ||
        target === inputs.header ||
        target === inputs.doubleQuote ||
        target === inputs.trim ||
        target === inputs.strict
      ) {
        setPresetPressed(null);
      }
      update();
    }

    rootBox.addEventListener("input", onControlChange);
    rootBox.addEventListener("change", onControlChange);
    if (spansToggle) {
      spansToggle.addEventListener("change", function () {
        spans = spansToggle.checked;
        printout.setAttribute("data-spans", spans ? "on" : "off");
      });
      printout.setAttribute("data-spans", spans ? "on" : "off");
    }
    source.addEventListener("scroll", function () {
      if (gutter) gutter.scrollTop = source.scrollTop;
    });

    source.value = SAMPLES.people;
    applyPreset("csv");
    setSamplePressed("people");
    update();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", function () {
      initMini();
      initWorkbench();
    });
  } else {
    initMini();
    initWorkbench();
  }
})();
