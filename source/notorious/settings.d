/// Persisted UI settings for Notorious (font size, custom sticky palette, pane splits, theme, scrollbar style).
module notorious.settings;

import dew : ColorRgba;
import std.algorithm : clamp;
import std.file : exists, mkdirRecurse, readText, write;
import std.json : JSONType, JSONValue, parseJSON;
import std.path : buildPath, dirName;
import std.string : strip, toLower;

struct NotoriousSettings
{
    int fontSize = 14;
    ColorRgba[] customColors;
    float sidebarWidth = 180f;
    float catalogWidth = 264f;
    float sourceNavWidth = 220f;
    bool hasThemeOverride;
    bool isDark;
    string scrollbarStyle = "proximity";
    string workspaceMode = "classic";
    string fontSmoothing = "os-default";
    string vectorSmoothing = "os-default";
    string stickyTaskbarMode = "per-screen";
}

string defaultSettingsPath(string notesRoot) @safe
{
    auto root = dirName(notesRoot);
    return buildPath(root, "settings.json");
}

NotoriousSettings loadNotoriousSettings(string notesRoot) @trusted
{
    NotoriousSettings s;
    auto path = defaultSettingsPath(notesRoot);
    if (!exists(path))
        return s;
    try
    {
        auto j = parseJSON(readText(path));
        if (j.type != JSONType.object)
            return s;
        if ("fontSize" in j && j["fontSize"].type == JSONType.integer)
            s.fontSize = cast(int) clamp(j["fontSize"].integer, 8L, 72L);
        if ("sidebarWidth" in j && (j["sidebarWidth"].type == JSONType.float_ || j["sidebarWidth"].type == JSONType.integer))
        {
            const v = j["sidebarWidth"].type == JSONType.float_ ? cast(float) j["sidebarWidth"].floating : cast(float) j["sidebarWidth"].integer;
            s.sidebarWidth = clamp(v, 140f, 360f);
        }
        if ("catalogWidth" in j && (j["catalogWidth"].type == JSONType.float_ || j["catalogWidth"].type == JSONType.integer))
        {
            const v = j["catalogWidth"].type == JSONType.float_ ? cast(float) j["catalogWidth"].floating : cast(float) j["catalogWidth"].integer;
            s.catalogWidth = clamp(v, 220f, 520f);
        }
        if ("sourceNavWidth" in j && (j["sourceNavWidth"].type == JSONType.float_ || j["sourceNavWidth"].type == JSONType.integer))
        {
            const v = j["sourceNavWidth"].type == JSONType.float_ ? cast(float) j["sourceNavWidth"].floating : cast(float) j["sourceNavWidth"].integer;
            s.sourceNavWidth = clamp(v, 150f, 420f);
        }
        if ("hasThemeOverride" in j && j["hasThemeOverride"].type == JSONType.true_)
            s.hasThemeOverride = true;
        if ("isDark" in j && j["isDark"].type == JSONType.true_)
            s.isDark = true;
        if ("scrollbarStyle" in j && j["scrollbarStyle"].type == JSONType.string)
        {
            auto sb = j["scrollbarStyle"].str.strip.toLower;
            if (sb == "macos" || sb == "proximity")
                s.scrollbarStyle = sb;
        }
        if ("workspaceMode" in j && j["workspaceMode"].type == JSONType.string)
        {
            auto wm = j["workspaceMode"].str.strip.toLower;
            if (wm == "table")
                wm = "canvas";
            if (wm == "classic" || wm == "grid" || wm == "canvas")
                s.workspaceMode = wm;
        }
        if ("fontSmoothing" in j && j["fontSmoothing"].type == JSONType.string)
        {
            auto fs = j["fontSmoothing"].str.strip.toLower;
            if (fs.length)
                s.fontSmoothing = fs;
        }
        if ("vectorSmoothing" in j && j["vectorSmoothing"].type == JSONType.string)
        {
            auto vs = j["vectorSmoothing"].str.strip.toLower;
            if (vs.length)
                s.vectorSmoothing = vs;
        }
        if ("stickyTaskbarMode" in j && j["stickyTaskbarMode"].type == JSONType.string)
        {
            auto tm = j["stickyTaskbarMode"].str.strip.toLower;
            if (tm == "per-screen" || tm == "individual")
                s.stickyTaskbarMode = tm;
        }
        if ("customColors" in j && j["customColors"].type == JSONType.array)
        {
            foreach (c; j["customColors"].array)
            {
                if (c.type == JSONType.object && "r" in c && "g" in c && "b" in c)
                {
                    s.customColors ~= ColorRgba.rgb(
                        cast(ubyte) clamp(c["r"].integer, 0L, 255L),
                        cast(ubyte) clamp(c["g"].integer, 0L, 255L),
                        cast(ubyte) clamp(c["b"].integer, 0L, 255L),
                    );
                }
            }
        }
    }
    catch (Exception)
    {
    }
    return s;
}

void saveNotoriousSettings(string notesRoot, const ref NotoriousSettings s) @safe
{
    auto path = defaultSettingsPath(notesRoot);
    auto dir = dirName(path);
    if (!exists(dir))
        mkdirRecurse(dir);

    JSONValue j = parseJSON("{}");
    j["fontSize"] = JSONValue(s.fontSize);
    j["sidebarWidth"] = JSONValue(cast(double) s.sidebarWidth);
    j["catalogWidth"] = JSONValue(cast(double) s.catalogWidth);
    j["sourceNavWidth"] = JSONValue(cast(double) s.sourceNavWidth);
    j["hasThemeOverride"] = JSONValue(s.hasThemeOverride);
    j["isDark"] = JSONValue(s.isDark);
    j["scrollbarStyle"] = JSONValue(s.scrollbarStyle);
    j["workspaceMode"] = JSONValue(s.workspaceMode);
    j["fontSmoothing"] = JSONValue(s.fontSmoothing);
    j["vectorSmoothing"] = JSONValue(s.vectorSmoothing);
    j["stickyTaskbarMode"] = JSONValue(s.stickyTaskbarMode);

    JSONValue[] arr;
    foreach (c; s.customColors)
    {
        JSONValue cj = parseJSON("{}");
        cj["r"] = JSONValue(cast(int) c.r);
        cj["g"] = JSONValue(cast(int) c.g);
        cj["b"] = JSONValue(cast(int) c.b);
        arr ~= cj;
    }
    j["customColors"] = JSONValue(arr);
    try
        write(path, j.toPrettyString());
    catch (Exception)
    {
    }
}

void addCustomColor(ref NotoriousSettings s, ColorRgba c) @safe
{
    foreach (existing; s.customColors)
        if (existing.r == c.r && existing.g == c.g && existing.b == c.b)
            return;
    s.customColors ~= c;
}
