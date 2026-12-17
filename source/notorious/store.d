/// Filesystem catalog of notes (JSON-ish simple format per note).
module notorious.store;

import std.algorithm : filter, map, sort;
import std.array : array, appender;
import std.datetime : Clock, UTC;
import std.file;
import std.json;
import std.path;
import std.string : strip;
import notorious.model;
import dew : ColorRgba;

struct NoteStore
{
    string rootDir;
    private NoteDoc[] cachedDocs;
    private bool cacheValid;

    void invalidateCache() @safe nothrow
    {
        cacheValid = false;
        cachedDocs = null;
    }

    static NoteStore openDefault() @safe
    {
        NoteStore s;
        s.rootDir = defaultNotesDir();
        if (!exists(s.rootDir))
            mkdirRecurse(s.rootDir);
        return s;
    }

    void ensureSeed() @safe
    {
        if (listMeta().length)
            return;
        auto n = newNote("Welcome to Notorious");
        n.bodyText =
            "Notorious mixes Notepad and sticky notes.\n\n" ~
            "• Catalog: list / grid / search\n" ~
            "• Per-note background color\n" ~
            "• Text <-> Canvas mode (Undo to reverse)\n" ~
            "• Ctrl+C copies HTML without the sticky background\n" ~
            "• Ctrl+Shift+C copies Markdown\n";
        save(n);
    }

    string pathFor(string id) const @safe
    {
        return buildPath(rootDir, id ~ ".json");
    }

    NoteDoc[] listAll() @trusted
    {
        if (cacheValid)
            return cachedDocs.dup;
        NoteDoc[] out_;
        if (!exists(rootDir))
            return out_;
        foreach (DirEntry e; dirEntries(rootDir, "*.json", SpanMode.shallow))
        {
            try
                out_ ~= loadFile(e.name);
            catch (Exception)
            {
            }
        }
        out_.sort!((a, b) {
            if (a.pinned != b.pinned)
                return a.pinned;
            return a.updatedIso > b.updatedIso;
        });
        cachedDocs = out_;
        cacheValid = true;
        return out_.dup;
    }

    string[] foldersList() @safe
    {
        import std.algorithm : sort;
        bool[string] seen;
        seen["Inbox"] = true;
        foreach (ref d; listAll())
        {
            if (d.folder.length)
                seen[d.folder] = true;
        }
        string[] list;
        foreach (k, _; seen)
            if (k != "Inbox")
                list ~= k;
        list.sort();
        return ["Inbox"] ~ list;
    }

    struct NoteMeta
    {
        string id;
        string title;
        string updatedIso;
        ColorRgba background;
        NoteMode mode;
    }

    NoteMeta[] listMeta() @safe
    {
        return listAll().map!(n => NoteMeta(n.id, n.title, n.updatedIso, n.background, n.mode)).array;
    }

    NoteDoc load(string id) @safe
    {
        return loadFile(pathFor(id));
    }

    void save(ref NoteDoc doc) @safe
    {
        import std.format : format;
        auto now = Clock.currTime(UTC());
        doc.updatedIso = format("%04d-%02d-%02dT%02d:%02d:%02dZ",
            now.year, now.month, now.day, now.hour, now.minute, now.second);
        auto text = docToJson(doc).toPrettyString;
        std.file.write(pathFor(doc.id), text);
        invalidateCache();
    }

    /// Persist Table coordinates/Z-order without mutating `updatedIso` or list sort timestamps.
    void saveLayoutOnly(const ref NoteDoc doc) @safe
    {
        auto text = docToJson(doc).toPrettyString;
        std.file.write(pathFor(doc.id), text);
        if (cacheValid)
        {
            foreach (ref c; cachedDocs)
            {
                if (c.id == doc.id)
                {
                    c.tableX = doc.tableX;
                    c.tableY = doc.tableY;
                    c.tableZ = doc.tableZ;
                    return;
                }
            }
            invalidateCache();
        }
    }

    void remove(string id) @safe
    {
        auto p = pathFor(id);
        if (exists(p))
            std.file.remove(p);
        invalidateCache();
    }

    NoteDoc[] search(string query) @safe
    {
        import std.string : toLower;
        auto q = query.strip.toLower;
        if (!q.length)
            return listAll();
        return listAll().filter!(n =>
            n.title.toLower.canFind(q)
            || n.bodyText.toLower.canFind(q)
            || n.folder.toLower.canFind(q)
            || n.checklist.map!(c => c.text.toLower).joiner(" ").canFind(q)
            || n.canvasTexts.map!(c => c.text.toLower).joiner(" ").canFind(q)).array;
    }
}

string defaultNotesDir() @safe
{
    version (Windows)
    {
        import std.process : environment;
        auto appdata = environment.get("APPDATA", expandTilde("~"));
        return buildPath(appdata, "Notorious", "notes");
    }
    else
    {
        return expandTilde("~/.local/share/notorious/notes");
    }
}

private:

import std.algorithm : canFind, joiner;

NoteDoc loadFile(string path) @trusted
{
    auto bytes = cast(char[]) read(path);
    auto j = parseJSON(bytes.idup);
    return jsonToDoc(j);
}

JSONValue docToJson(const ref NoteDoc doc) @safe
{
    import std.math : isNaN;

    JSONValue o;
    o["id"] = doc.id;
    o["title"] = doc.title;
    o["folder"] = doc.folder.length ? doc.folder : "Inbox";
    o["pinned"] = doc.pinned;
    o["isChecklist"] = doc.isChecklist;
    o["mode"] = cast(string) doc.mode;
    if (!isNaN(doc.tableX))
        o["tableX"] = doc.tableX;
    if (!isNaN(doc.tableY))
        o["tableY"] = doc.tableY;
    if (doc.tableZ != 0)
        o["tableZ"] = doc.tableZ;
    JSONValue[] tagsArr;
    foreach (tg; doc.tags)
        tagsArr ~= JSONValue(tg);
    o["tags"] = tagsArr;
    JSONValue[] chkArr;
    foreach (it; doc.checklist)
    {
        JSONValue cj;
        cj["id"] = it.id;
        cj["text"] = it.text;
        cj["done"] = it.done;
        chkArr ~= cj;
    }
    o["checklist"] = chkArr;
    o["bodyText"] = doc.bodyText;
    o["lineEnding"] = cast(string) doc.lineEnding;
    o["encoding"] = cast(string) doc.encoding;
    o["updatedIso"] = doc.updatedIso;
    o["background"] = [
        "r": JSONValue(doc.background.r),
        "g": JSONValue(doc.background.g),
        "b": JSONValue(doc.background.b),
        "a": JSONValue(doc.background.a),
    ];
    JSONValue[] spans;
    foreach (s; doc.spans)
    {
        JSONValue sj;
        sj["start"] = s.start;
        sj["end"] = s.end;
        sj["bold"] = s.bold;
        sj["fontSize"] = s.fontSize;
        sj["fontFamily"] = s.fontFamily;
        spans ~= sj;
    }
    o["spans"] = spans;
    JSONValue[] cts;
    foreach (c; doc.canvasTexts)
    {
        JSONValue cj;
        cj["id"] = c.id;
        cj["text"] = c.text;
        cj["x"] = c.x;
        cj["y"] = c.y;
        cj["fontSize"] = c.fontSize;
        cj["bold"] = c.bold;
        cj["fontFamily"] = c.fontFamily;
        cts ~= cj;
    }
    o["canvasTexts"] = cts;
    JSONValue[] sh;
    foreach (s; doc.shapes)
    {
        JSONValue sj;
        sj["id"] = s.id;
        sj["kind"] = s.kind;
        sj["x"] = s.x;
        sj["y"] = s.y;
        sj["w"] = s.w;
        sj["h"] = s.h;
        sj["label"] = s.label;
        sh ~= sj;
    }
    o["shapes"] = sh;
    return o;
}

private float jsonFloat(JSONValue v) @trusted
{
    if (v.type == JSONType.float_)
        return cast(float) v.floating;
    if (v.type == JSONType.integer)
        return cast(float) v.integer;
    return 0;
}

NoteDoc jsonToDoc(JSONValue j) @trusted
{
    NoteDoc d;
    d.id = j["id"].str;
    d.title = j["title"].str;
    if ("folder" in j && j["folder"].type == JSONType.string && j["folder"].str.length)
        d.folder = j["folder"].str;
    if ("pinned" in j && (j["pinned"].type == JSONType.true_ || j["pinned"].type == JSONType.false_))
        d.pinned = j["pinned"].boolean;
    if ("isChecklist" in j && (j["isChecklist"].type == JSONType.true_ || j["isChecklist"].type == JSONType.false_))
        d.isChecklist = j["isChecklist"].boolean;
    if ("tags" in j && j["tags"].type == JSONType.array)
        foreach (tg; j["tags"].array)
            if (tg.type == JSONType.string && tg.str.length)
                d.tags ~= tg.str;
    if ("checklist" in j && j["checklist"].type == JSONType.array)
        foreach (it; j["checklist"].array)
        {
            ChecklistItem ci;
            if ("id" in it)
                ci.id = it["id"].str;
            if ("text" in it)
                ci.text = it["text"].str;
            if ("done" in it)
                ci.done = it["done"].boolean;
            d.checklist ~= ci;
        }
    auto modeStr = ("mode" in j && j["mode"].type == JSONType.string) ? j["mode"].str : "text";
    d.mode = modeStr == "canvas" ? NoteMode.canvas : (modeStr == "doc" ? NoteMode.doc : NoteMode.text);
    d.bodyText = j["bodyText"].str;
    if ("lineEnding" in j)
        d.lineEnding = cast(LineEnding) j["lineEnding"].str;
    if ("encoding" in j)
        d.encoding = cast(TextEncoding) j["encoding"].str;
    if ("updatedIso" in j)
        d.updatedIso = j["updatedIso"].str;
    if ("background" in j)
    {
        auto b = j["background"];
        d.background = ColorRgba(
            cast(ubyte) b["r"].integer,
            cast(ubyte) b["g"].integer,
            cast(ubyte) b["b"].integer,
            cast(ubyte) b["a"].integer);
    }
    if ("spans" in j)
        foreach (s; j["spans"].array)
        {
            TextSpan sp;
            sp.start = cast(size_t) s["start"].integer;
            sp.end = cast(size_t) s["end"].integer;
            sp.bold = s["bold"].boolean;
            sp.fontSize = jsonFloat(s["fontSize"]);
            if ("fontFamily" in s)
                sp.fontFamily = s["fontFamily"].str;
            d.spans ~= sp;
        }
    if ("canvasTexts" in j)
        foreach (c; j["canvasTexts"].array)
        {
            CanvasText ct;
            ct.id = c["id"].str;
            ct.text = c["text"].str;
            ct.x = jsonFloat(c["x"]);
            ct.y = jsonFloat(c["y"]);
            ct.fontSize = jsonFloat(c["fontSize"]);
            ct.bold = c["bold"].boolean;
            if ("fontFamily" in c)
                ct.fontFamily = c["fontFamily"].str;
            d.canvasTexts ~= ct;
        }
    if ("shapes" in j)
        foreach (s; j["shapes"].array)
        {
            CanvasShape sh;
            sh.id = s["id"].str;
            sh.kind = s["kind"].str;
            sh.x = jsonFloat(s["x"]);
            sh.y = jsonFloat(s["y"]);
            sh.w = jsonFloat(s["w"]);
            sh.h = jsonFloat(s["h"]);
            if ("label" in s)
                sh.label = s["label"].str;
            d.shapes ~= sh;
        }
    if (modeStr == "doc")
        d.mode = NoteMode.doc;
    if ("tableX" in j && (j["tableX"].type == JSONType.float_ || j["tableX"].type == JSONType.integer))
        d.tableX = jsonFloat(j["tableX"]);
    if ("tableY" in j && (j["tableY"].type == JSONType.float_ || j["tableY"].type == JSONType.integer))
        d.tableY = jsonFloat(j["tableY"]);
    if ("tableZ" in j && j["tableZ"].type == JSONType.integer)
        d.tableZ = cast(int) j["tableZ"].integer;
    return d;
}
