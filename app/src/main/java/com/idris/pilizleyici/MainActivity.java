package com.idris.pilizleyici;

import android.app.*;
import android.app.usage.*;
import android.content.*;
import android.content.pm.*;
import android.net.Uri;
import android.os.*;
import android.provider.Settings;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;

public class MainActivity extends Activity {
    static class Row { String text, pkg; Row(String t, String p) { text = t; pkg = p; } }
    final String[] tabs = {"Son 12 saat", "Çalışan servisler", "Süreçler", "Uyandırma kilitleri",
            "Pil raporu", "Devre dışı uygulamalar", "Devre dışı servisler", "Kaldırılanlar"};
    final List<Row> rows = new ArrayList<>();
    ArrayAdapter<String> adapter;
    int current, request;

    @Override public void onCreate(Bundle b) {
        super.onCreate(b);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setFitsSystemWindows(true);
        Spinner spinner = new Spinner(this);
        spinner.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_spinner_dropdown_item, tabs));
        Button refresh = new Button(this);
        refresh.setText("Yenile");
        refresh.setOnClickListener(v -> load());
        ListView list = new ListView(this);
        adapter = new ArrayAdapter<>(this, android.R.layout.simple_list_item_1);
        list.setAdapter(adapter);
        list.setOnItemClickListener((p, v, i, id) -> {
            String pkg = rows.get(i).pkg;
            if (pkg == null) return;
            try {
                startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + pkg)));
            } catch (Exception e) { Toast.makeText(this, "Ayar sayfası açılamadı", Toast.LENGTH_SHORT).show(); }
        });
        spinner.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            public void onItemSelected(AdapterView<?> p, View v, int i, long id) { current = i; load(); }
            public void onNothingSelected(AdapterView<?> p) {}
        });
        root.addView(spinner);
        root.addView(refresh);
        root.addView(list);
        setContentView(root);
    }

    void load() {
        final int tab = current, req = ++request;
        rows.clear();
        adapter.clear();
        adapter.add("Yükleniyor...");
        new Thread(() -> {
            List<Row> out = new ArrayList<>();
            try { collect(tab, out); } catch (Exception e) { out.add(new Row("Hata: " + e, null)); }
            runOnUiThread(() -> {
                if (req != request) return;
                rows.clear();
                rows.addAll(out);
                if (rows.isEmpty()) rows.add(new Row("Kayıt bulunamadı", null));
                adapter.clear();
                for (Row r : rows) adapter.add(r.text);
            });
        }).start();
    }

    String label(ApplicationInfo a) { return a.loadLabel(getPackageManager()) + "\n" + a.packageName; }

    void collect(int tab, List<Row> out) throws Exception {
        PackageManager pm = getPackageManager();
        if (tab == 0) usage(out);
        else if (tab == 1) dump(out, "activity services", "ServiceRecord{");
        else if (tab == 2) dump(out, "activity processes", "ProcessRecord{");
        else if (tab == 3) dump(out, "power", "_WAKE_LOCK");
        else if (tab == 4) dump(out, "batterystats --charged", "wake", "Wake", "Estimated", "Uid ");
        else if (tab == 5) {
            for (ApplicationInfo a : pm.getInstalledApplications(0))
                if (!a.enabled) out.add(new Row(label(a), a.packageName));
        } else if (tab == 6) {
            for (PackageInfo p : pm.getInstalledPackages(0)) {
                try {
                    PackageInfo full = pm.getPackageInfo(p.packageName,
                            PackageManager.GET_SERVICES | PackageManager.MATCH_DISABLED_COMPONENTS);
                    if (full.services == null) continue;
                    for (ServiceInfo s : full.services) {
                        int state = pm.getComponentEnabledSetting(new ComponentName(s.packageName, s.name));
                        boolean off = state == PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                                || (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && !s.enabled);
                        if (off) out.add(new Row(s.name + "\n" + s.packageName, s.packageName));
                    }
                } catch (Exception ignored) {}
            }
        } else {
            for (ApplicationInfo a : pm.getInstalledApplications(PackageManager.MATCH_UNINSTALLED_PACKAGES))
                if ((a.flags & ApplicationInfo.FLAG_INSTALLED) == 0) out.add(new Row(label(a), a.packageName));
        }
    }

    void usage(List<Row> out) {
        AppOpsManager ops = getSystemService(AppOpsManager.class);
        int mode = ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), getPackageName());
        boolean granted = mode == AppOpsManager.MODE_ALLOWED || (mode == AppOpsManager.MODE_DEFAULT
                && checkSelfPermission("android.permission.PACKAGE_USAGE_STATS") == PackageManager.PERMISSION_GRANTED);
        if (!granted) {
            runOnUiThread(() -> startActivity(new Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)));
            out.add(new Row("Kullanım erişimi izni verin, sonra Yenile'ye basın", null));
            return;
        }
        long now = System.currentTimeMillis();
        UsageEvents events = getSystemService(UsageStatsManager.class).queryEvents(now - 12 * 3600_000L, now);
        UsageEvents.Event e = new UsageEvents.Event();
        Map<String, int[]> count = new HashMap<>();
        while (events.getNextEvent(e)) {
            int t = e.getEventType();
            if (t == UsageEvents.Event.ACTIVITY_RESUMED) count.computeIfAbsent(e.getPackageName(), k -> new int[2])[0]++;
            if (t == UsageEvents.Event.FOREGROUND_SERVICE_START) count.computeIfAbsent(e.getPackageName(), k -> new int[2])[1]++;
        }
        List<Map.Entry<String, int[]>> sorted = new ArrayList<>(count.entrySet());
        sorted.sort((x, y) -> y.getValue()[1] - x.getValue()[1]);
        for (Map.Entry<String, int[]> x : sorted)
            out.add(new Row(x.getKey() + "\nÖn plan servisi: " + x.getValue()[1]
                    + " kez, ekran açılışı: " + x.getValue()[0] + " kez", x.getKey()));
    }

    void dump(List<Row> out, String args, String... keys) throws Exception {
        if (checkSelfPermission("android.permission.DUMP") != PackageManager.PERMISSION_GRANTED) {
            out.add(new Row("Bu bölüm için bilgisayardan bir kez ADB izni gerekli (BENIOKU dosyasına bakın)", null));
            return;
        }
        java.lang.Process p = new ProcessBuilder(("/system/bin/dumpsys " + args).split(" "))
                .redirectErrorStream(true).start();
        List<String> raw = new ArrayList<>();
        try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
            String line;
            while ((line = r.readLine()) != null) {
                if (line.contains("Permission Denial") || line.contains("Can't find service")) raw.add(line.trim());
                for (String k : keys)
                    if (line.contains(k)) { raw.add(line.trim()); break; }
            }
        }
        for (String s : new LinkedHashSet<>(raw)) {
            if (out.size() >= 500) break;
            out.add(new Row(s, null));
        }
    }
}
