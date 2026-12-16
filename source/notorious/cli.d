/// Agent-drivable FreeCLI commands for Notorious (`list`, `get`, `search`, `create`, `update`, `delete`, `checklist`, `folders`, `open`, `help`).
module notorious.cli;

import std.algorithm : canFind, startsWith;
import std.array : appender, split;
import std.conv : to;
import std.json;
import std.stdio : stderr, stdin, stdout, write, writeln, writefln;
import std.string : strip, toLower;
import std.uuid : randomUUID;

import dew : ColorRgba;
import notorious.model;
import notorious.store;
import notorious.versioninfo;

private enum string cliHelpText = import("help.sdl");

bool isCliSubcommand(string arg) @safe pure nothrow
{
    switch (arg)
    {
    case "list":
    case "get":
    case "search":
    case "create":
    case "update":
    case "delete":
    case "checklist":
    case "folders":
    case "open":
    case "help":
        return true;
    default:
        return false;
    }
}

struct CliResult
{
    int exitCode;
    string stdoutText;
    string stderrText;
    string openNoteId;
}

/// Dispatch a CLI command against an arbitrary `NoteStore` (testable without global state).
CliResult runCliCommand(ref NoteStore store, string[] args, string stdinText = "") @trusted
{
    CliResult res;
    if (args.length < 2)
    {
        res.exitCode = 2;
        res.stderrText = "No command given. Run `notorious help`.";
        return res;
    }

    auto cmd = args[1];
    auto rest = args[2 .. $];

    bool asJson = false;
    bool helpWanted = false;
    string folder = "";
    string tagsRaw = "";
    bool hasTags = false;
    string title = "";
    bool hasTitle = false;
    string bodyStr = "";
    bool hasBody = false;
    string appendStr = "";
    bool hasAppend = false;
    bool asChecklist = false;
    bool pin = false;
    bool unpin = false;
    bool filterPinned = false;
    string filterTag = "";
    string[] pos;

    for (size_t i = 0; i < rest.length; i++)
    {
        auto a = rest[i];
        if (a == "--json")
            asJson = true;
        else if (a == "--help" || a == "-h")
            helpWanted = true;
        else if (a == "--checklist")
            asChecklist = true;
        else if (a == "--pin")
            pin = true;
        else if (a == "--unpin")
            unpin = true;
        else if (a == "--pinned")
            filterPinned = true;
        else if (a.startsWith("--folder="))
            folder = a["--folder=".length .. $];
        else if (a == "--folder" && i + 1 < rest.length)
            folder = rest[++i];
        else if (a.startsWith("--tag="))
            filterTag = a["--tag=".length .. $];
        else if (a == "--tag" && i + 1 < rest.length)
            filterTag = rest[++i];
        else if (a.startsWith("--tags="))
        {
            tagsRaw = a["--tags=".length .. $];
            hasTags = true;
        }
        else if (a == "--tags" && i + 1 < rest.length)
        {
            tagsRaw = rest[++i];
            hasTags = true;
        }
        else if (a.startsWith("--title="))
        {
            title = a["--title=".length .. $];
            hasTitle = true;
        }
        else if (a == "--title" && i + 1 < rest.length)
        {
            title = rest[++i];
            hasTitle = true;
        }
        else if (a.startsWith("--body="))
        {
            bodyStr = a["--body=".length .. $];
            hasBody = true;
        }
        else if (a == "--body" && i + 1 < rest.length)
        {
            bodyStr = rest[++i];
            hasBody = true;
        }
        else if (a.startsWith("--append="))
        {
            appendStr = a["--append=".length .. $];
            hasAppend = true;
        }
        else if (a == "--append" && i + 1 < rest.length)
        {
            appendStr = rest[++i];
            hasAppend = true;
        }
        else
            pos ~= a;
    }

    if (helpWanted || cmd == "help")
    {
        res.stdoutText = formatHumanHelp();
        return res;
    }

    if (hasBody && bodyStr == "-")
        bodyStr = stdinText;

    switch (cmd)
    {
    case "folders":
    {
        auto fl = store.foldersList();
        if (asJson)
        {
            JSONValue arr = JSONValue.emptyArray;
            foreach (f; fl)
                arr.array ~= JSONValue(f);
            res.stdoutText = arr.toPrettyString();
        }
        else
        {
            auto ap = appender!string();
            foreach (f; fl)
            {
                ap.put(f);
                ap.put("\n");
            }
            res.stdoutText = ap.data.strip;
        }
        return res;
    }
    case "list":
    {
        auto docs = store.listAll();
        NoteDoc[] filtered;
        foreach (ref d; docs)
        {
            if (folder.length && d.folder.toLower != folder.toLower)
                continue;
            if (filterPinned && !d.pinned)
                continue;
            if (filterTag.length)
            {
                bool matchedTag = false;
                foreach (tg; d.tags)
                    if (tg.toLower == filterTag.toLower)
                        matchedTag = true;
                if (!matchedTag)
                    continue;
            }
            filtered ~= d;
        }
        if (asJson)
        {
            JSONValue arr = JSONValue.emptyArray;
            foreach (ref d; filtered)
                arr.array ~= noteSummaryToJson(d);
            res.stdoutText = arr.toPrettyString();
        }
        else
        {
            auto ap = appender!string();
            foreach (i, ref d; filtered)
            {
                if (i)
                    ap.put("\n");
                ap.put(d.id);
                ap.put(" | ");
                ap.put(d.folder);
                ap.put(d.pinned ? " [PIN] " : " ");
                ap.put(d.isChecklist ? "[checklist] " : "");
                ap.put(d.title);
            }
            res.stdoutText = filtered.length ? ap.data : "No notes found.";
        }
        return res;
    }
    case "search":
    {
        auto query = pos.length ? joinSpace(pos) : "";
        auto docs = store.search(query);
        if (asJson)
        {
            JSONValue arr = JSONValue.emptyArray;
            foreach (ref d; docs)
                arr.array ~= noteSummaryToJson(d);
            res.stdoutText = arr.toPrettyString();
        }
        else
        {
            auto ap = appender!string();
            foreach (i, ref d; docs)
            {
                if (i)
                    ap.put("\n");
                ap.put(d.id);
                ap.put(" | ");
                ap.put(d.folder);
                ap.put(" | ");
                ap.put(d.title);
            }
            res.stdoutText = docs.length ? ap.data : "No matching notes.";
        }
        return res;
    }
    case "get":
    {
        if (!pos.length)
        {
            res.exitCode = 2;
            res.stderrText = "Usage: notorious get <id|title> [--json]";
            return res;
        }
        NoteDoc doc;
        string err;
        if (!resolveNote(store, pos[0], doc, err))
        {
            res.exitCode = 1;
            res.stderrText = err;
            return res;
        }
        res.stdoutText = asJson ? noteFullToJson(doc).toPrettyString() : formatNoteText(doc);
        return res;
    }
    case "create":
    {
        auto noteTitle = hasTitle && title.strip.length ? title.strip : (pos.length ? joinSpace(pos) : "Untitled");
        auto noteFolder = folder.length ? folder : "Inbox";
        auto doc = newNote(noteTitle, noteFolder, asChecklist);
        if (pin)
            doc.pinned = true;
        if (hasTags)
            doc.tags = splitTags(tagsRaw);
        if (hasBody)
        {
            doc.bodyText = bodyStr;
            if (asChecklist)
            {
                doc.isChecklist = false;
                convertNoteToChecklist(doc);
            }
        }
        store.save(doc);
        res.stdoutText = asJson ? noteFullToJson(doc).toPrettyString() : ("created " ~ doc.id ~ " (" ~ doc.title ~ ")");
        return res;
    }
    case "update":
    {
        if (!pos.length)
        {
            res.exitCode = 2;
            res.stderrText = "Usage: notorious update <id|title> [--title=...] [--body=...|-] [--append=...] [--folder=...] [--tags=...] [--pin|--unpin] [--json]";
            return res;
        }
        NoteDoc doc;
        string err;
        if (!resolveNote(store, pos[0], doc, err))
        {
            res.exitCode = 1;
            res.stderrText = err;
            return res;
        }
        if (hasTitle && title.strip.length)
            doc.title = title.strip;
        if (folder.length)
            doc.folder = folder;
        if (hasTags)
            doc.tags = splitTags(tagsRaw);
        if (pin)
            doc.pinned = true;
        else if (unpin)
            doc.pinned = false;
        if (hasBody)
            doc.bodyText = bodyStr;
        if (hasAppend)
        {
            if (doc.bodyText.length)
                doc.bodyText ~= "\n" ~ appendStr;
            else
                doc.bodyText = appendStr;
        }
        store.save(doc);
        res.stdoutText = asJson ? noteFullToJson(doc).toPrettyString() : ("updated " ~ doc.id ~ " (" ~ doc.title ~ ")");
        return res;
    }
    case "delete":
    {
        if (!pos.length)
        {
            res.exitCode = 2;
            res.stderrText = "Usage: notorious delete <id|title> [--json]";
            return res;
        }
        NoteDoc doc;
        string err;
        if (!resolveNote(store, pos[0], doc, err))
        {
            res.exitCode = 1;
            res.stderrText = err;
            return res;
        }
        store.remove(doc.id);
        if (asJson)
        {
            JSONValue o = JSONValue.emptyObject;
            o["deleted"] = JSONValue(true);
            o["id"] = JSONValue(doc.id);
            o["title"] = JSONValue(doc.title);
            res.stdoutText = o.toPrettyString();
        }
        else
            res.stdoutText = "deleted " ~ doc.id ~ " (" ~ doc.title ~ ")";
        return res;
    }
    case "checklist":
    {
        if (pos.length < 2)
        {
            res.exitCode = 2;
            res.stderrText = "Usage: notorious checklist <id|title> add <text> | toggle <index|id> | remove <index|id> | to-checklist | to-note [--json]";
            return res;
        }
        NoteDoc doc;
        string err;
        if (!resolveNote(store, pos[0], doc, err))
        {
            res.exitCode = 1;
            res.stderrText = err;
            return res;
        }
        auto op = pos[1];
        if (op == "to-checklist")
        {
            convertNoteToChecklist(doc);
        }
        else if (op == "to-note")
        {
            convertChecklistToNote(doc);
        }
        else if (op == "add")
        {
            if (pos.length < 3)
            {
                res.exitCode = 2;
                res.stderrText = "Pass item text after `add`.";
                return res;
            }
            if (!doc.isChecklist)
                convertNoteToChecklist(doc);
            auto text = joinSpace(pos[2 .. $]);
            if (doc.checklist.length == 1 && !doc.checklist[0].text.length)
                doc.checklist[0].text = text;
            else
                doc.checklist ~= ChecklistItem(randomUUID().toString, text, false);
        }
        else if (op == "toggle" || op == "remove")
        {
            if (pos.length < 3)
            {
                res.exitCode = 2;
                res.stderrText = "Pass 1-based item index or item id.";
                return res;
            }
            const idx = findChecklistIndex(doc, pos[2]);
            if (idx == size_t.max)
            {
                res.exitCode = 1;
                res.stderrText = "Checklist item not found: " ~ pos[2];
                return res;
            }
            if (op == "toggle")
                doc.checklist[idx].done = !doc.checklist[idx].done;
            else
                doc.checklist = doc.checklist[0 .. idx] ~ doc.checklist[idx + 1 .. $];
        }
        else
        {
            res.exitCode = 2;
            res.stderrText = "Unknown checklist op: " ~ op;
            return res;
        }
        store.save(doc);
        res.stdoutText = asJson ? noteFullToJson(doc).toPrettyString() : formatNoteText(doc);
        return res;
    }
    case "open":
    {
        if (!pos.length)
        {
            res.exitCode = 2;
            res.stderrText = "Usage: notorious open <id|title>";
            return res;
        }
        NoteDoc doc;
        string err;
        if (!resolveNote(store, pos[0], doc, err))
        {
            res.exitCode = 1;
            res.stderrText = err;
            return res;
        }
        res.openNoteId = doc.id;
        return res;
    }
    default:
        res.exitCode = 2;
        res.stderrText = "Unknown command: " ~ cmd;
        return res;
    }
}

int dispatchCli(ref NoteStore store, string[] args, out string openNoteId) @trusted
{
    string stdinText;
    foreach (a; args)
    {
        if (a == "-" || a == "--body=-")
        {
            auto ap = appender!string();
            char[4096] buf;
            while (true)
            {
                auto part = stdin.rawRead(buf);
                if (!part.length)
                    break;
                ap.put(part);
            }
            stdinText = ap.data;
            break;
        }
    }
    auto res = runCliCommand(store, args, stdinText);
    openNoteId = res.openNoteId;
    if (res.stdoutText.length)
        writeln(res.stdoutText);
    if (res.stderrText.length)
        stderr.writeln(res.stderrText);
    stdout.flush();
    stderr.flush();
    return res.exitCode;
}

private:

bool resolveNote(ref NoteStore store, string key, out NoteDoc doc, out string error) @safe
{
    auto k = key.strip;
    auto all = store.listAll();
    foreach (ref d; all)
    {
        if (d.id == k)
        {
            doc = d;
            return true;
        }
    }
    NoteDoc[] prefixMatches;
    auto kl = k.toLower;
    foreach (ref d; all)
    {
        if (d.id.toLower.startsWith(kl))
            prefixMatches ~= d;
    }
    if (prefixMatches.length == 1)
    {
        doc = prefixMatches[0];
        return true;
    }
    NoteDoc[] titleMatches;
    foreach (ref d; all)
    {
        if (d.title.strip.toLower == kl)
            titleMatches ~= d;
    }
    if (titleMatches.length == 1)
    {
        doc = titleMatches[0];
        return true;
    }
    if (titleMatches.length > 1 || prefixMatches.length > 1)
    {
        error = "Ambiguous note key '" ~ key ~ "'. Use exact note ID.";
        return false;
    }
    error = "Note not found: " ~ key;
    return false;
}

size_t findChecklistIndex(const ref NoteDoc doc, string spec) @safe
{
    foreach (i, ref it; doc.checklist)
        if (it.id == spec)
            return i;
    try
    {
        auto oneBased = spec.strip.to!size_t;
        if (oneBased >= 1 && oneBased <= doc.checklist.length)
            return oneBased - 1;
    }
    catch (Exception)
    {
    }
    return size_t.max;
}

string[] splitTags(string raw) @safe
{
    string[] out_;
    foreach (p; raw.split(","))
    {
        auto t = p.strip;
        if (t.length)
            out_ ~= t;
    }
    return out_;
}

string joinSpace(string[] parts) @safe
{
    auto ap = appender!string();
    foreach (i, p; parts)
    {
        if (i)
            ap.put(" ");
        ap.put(p);
    }
    return ap.data;
}

JSONValue noteSummaryToJson(const ref NoteDoc doc) @trusted
{
    JSONValue o = JSONValue.emptyObject;
    o["id"] = JSONValue(doc.id);
    o["title"] = JSONValue(doc.title);
    o["folder"] = JSONValue(doc.folder);
    o["pinned"] = JSONValue(doc.pinned);
    o["isChecklist"] = JSONValue(doc.isChecklist);
    o["mode"] = JSONValue(cast(string) doc.mode);
    o["updatedIso"] = JSONValue(doc.updatedIso);
    JSONValue tags = JSONValue.emptyArray;
    foreach (t; doc.tags)
        tags.array ~= JSONValue(t);
    o["tags"] = tags;
    if (doc.isChecklist)
        o["checklistCount"] = JSONValue(doc.checklist.length);
    return o;
}

JSONValue noteFullToJson(const ref NoteDoc doc) @trusted
{
    auto o = noteSummaryToJson(doc);
    o["bodyText"] = JSONValue(doc.bodyText);
    JSONValue chk = JSONValue.emptyArray;
    foreach (i, ref it; doc.checklist)
    {
        JSONValue c = JSONValue.emptyObject;
        c["index"] = JSONValue(i + 1);
        c["id"] = JSONValue(it.id);
        c["text"] = JSONValue(it.text);
        c["done"] = JSONValue(it.done);
        chk.array ~= c;
    }
    o["checklist"] = chk;
    return o;
}

string formatNoteText(const ref NoteDoc doc) @safe
{
    auto ap = appender!string();
    ap.put("# ");
    ap.put(doc.title);
    ap.put("\n");
    ap.put("id: ");
    ap.put(doc.id);
    ap.put(" | folder: ");
    ap.put(doc.folder);
    if (doc.pinned)
        ap.put(" | pinned");
    ap.put("\n");
    if (doc.isChecklist)
    {
        foreach (i, ref it; doc.checklist)
        {
            ap.put((i + 1).to!string);
            ap.put(". ");
            ap.put(it.done ? "[x] " : "[ ] ");
            ap.put(it.text);
            ap.put("\n");
        }
    }
    else if (doc.bodyText.length)
    {
        ap.put("\n");
        ap.put(doc.bodyText);
        ap.put("\n");
    }
    return ap.data.strip;
}

string formatHumanHelp() @safe
{
    return appVersionLine() ~ "\n" ~ cliHelpText.strip;
}

unittest
{
    import std.file : mkdirRecurse, rmdirRecurse, tempDir;
    import std.path : buildPath;

    auto dir = buildPath(tempDir, "notorious-cli-test-" ~ randomUUID().toString);
    mkdirRecurse(dir);
    scope (exit)
        rmdirRecurse(dir);

    NoteStore s;
    s.rootDir = dir;

    auto cr = runCliCommand(s, ["notorious", "create", "--title", "Sprint Plan", "--folder", "Work", "--tags", "dev,urgent", "--body", "-", "--json"], "Ship v0.3.1\nTest CLI");
    assert(cr.exitCode == 0, cr.stderrText);
    auto createdJson = parseJSON(cr.stdoutText);
    auto id = createdJson["id"].str;
    assert(createdJson["folder"].str == "Work");
    assert(createdJson["tags"].array.length == 2);

    auto ls = runCliCommand(s, ["notorious", "list", "--folder", "Work", "--json"]);
    assert(ls.exitCode == 0 && parseJSON(ls.stdoutText).array.length == 1);

    auto sr = runCliCommand(s, ["notorious", "search", "Sprint", "--json"]);
    assert(sr.exitCode == 0 && parseJSON(sr.stdoutText).array.length == 1);

    auto up = runCliCommand(s, ["notorious", "update", "Sprint Plan", "--append", "Done item", "--pin", "--json"]);
    assert(up.exitCode == 0);
    assert(parseJSON(up.stdoutText)["pinned"].boolean);

    auto tc = runCliCommand(s, ["notorious", "checklist", id, "to-checklist", "--json"]);
    assert(tc.exitCode == 0 && parseJSON(tc.stdoutText)["isChecklist"].boolean);

    auto ad = runCliCommand(s, ["notorious", "checklist", id, "add", "Publish tag", "--json"]);
    assert(ad.exitCode == 0 && parseJSON(ad.stdoutText)["checklist"].array.length == 4);

    auto tg = runCliCommand(s, ["notorious", "checklist", id, "toggle", "1", "--json"]);
    assert(tg.exitCode == 0 && parseJSON(tg.stdoutText)["checklist"].array[0]["done"].boolean);

    auto tn = runCliCommand(s, ["notorious", "checklist", id, "to-note", "--json"]);
    assert(tn.exitCode == 0 && !parseJSON(tn.stdoutText)["isChecklist"].boolean);

    auto del = runCliCommand(s, ["notorious", "delete", id, "--json"]);
    assert(del.exitCode == 0 && parseJSON(del.stdoutText)["deleted"].boolean);
    assert(s.listAll().length == 0);
}
