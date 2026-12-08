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
            "Pil raporu", "Devre dışı uygulamalar", "Devre dışı servisler", "Kaldırılanlar", "Uygulama analizi"};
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
        Button export = new Button(this);
        export.setText("Raporu dışa aktar");
        export.setOnClickListener(v -> {
            export.setEnabled(false);
            export.setText("Rapor hazırlanıyor...");
            new Thread(() -> {
                Uri uri = null;
                String error = null;
                try { uri = saveReport(); } catch (Exception ex) { error = ex.toString(); }
                final Uri result = uri;
                final String message = error;
                runOnUiThread(() -> {
                    export.setEnabled(true);
                    export.setText("Raporu dışa aktar");
                    if (result == null) {
                        Toast.makeText(this, "Hata: " + message, Toast.LENGTH_LONG).show();
                        return;
                    }
                    Toast.makeText(this, "İndirilenler klasörüne kaydedildi", Toast.LENGTH_LONG).show();
                    Intent send = new Intent(Intent.ACTION_SEND).setType("text/plain")
                            .putExtra(Intent.EXTRA_STREAM, result).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    send.setClipData(ClipData.newRawUri("rapor", result));
                    startActivity(Intent.createChooser(send, "Raporu paylaş"));
                });
            }).start();
        });
        root.addView(export);
        android.app.job.JobScheduler jobs = getSystemService(android.app.job.JobScheduler.class);
        Button record = new Button(this);
        record.setText(jobs.getPendingJob(1) == null ? "Gece kaydı: kapalı" : "Gece kaydı: açık");
        record.setOnClickListener(v -> {
            if (jobs.getPendingJob(1) == null) {
                new File(getFilesDir(), "gecmis.txt").delete();
                jobs.schedule(new android.app.job.JobInfo.Builder(1, new ComponentName(this, SnapshotJob.class))
                        .setPeriodic(3600_000L).setPersisted(true).build());
                new Thread(() -> SnapshotJob.record(this)).start();
            } else jobs.cancel(1);
            record.setText(jobs.getPendingJob(1) == null ? "Gece kaydı: kapalı" : "Gece kaydı: açık");
        });
        root.addView(record);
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
        if (tab == 8) analyze(out);
        else if (tab == 0) usage(out);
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

    void analyze(List<Row> out) throws Exception {
        PackageManager pm = getPackageManager();
        long now = System.currentTimeMillis();
        Map<String, UsageStats> used = getSystemService(UsageStatsManager.class)
                .queryAndAggregateUsageStats(now - 30L * 86_400_000L, now);
        Map<String, Set<String>> running = new HashMap<>();
        java.util.regex.Pattern pattern = java.util.regex.Pattern.compile("ServiceRecord\\{\\S+ u\\d+ ([\\w.]+)/([^ }]+)");
        java.util.regex.Matcher m = pattern.matcher(full("activity services"));
        while (m.find()) running.computeIfAbsent(m.group(1), k -> new HashSet<>()).add(m.group(2));
        PowerManager power = getSystemService(PowerManager.class);
        List<Object[]> found = new ArrayList<>();
        for (ApplicationInfo a : pm.getInstalledApplications(0)) {
            if (a.packageName.equals(getPackageName()) || !a.enabled) continue;
            boolean system = (a.flags & ApplicationInfo.FLAG_SYSTEM) != 0;
            UsageStats u = used.get(a.packageName);
            long days = u == null || u.getLastTimeUsed() < 86_400_000L ? -1 : (now - u.getLastTimeUsed()) / 86_400_000L;
            int services = running.containsKey(a.packageName) ? running.get(a.packageName).size() : 0;
            boolean exempt = power.isIgnoringBatteryOptimizations(a.packageName);
            boolean boot = pm.checkPermission("android.permission.RECEIVE_BOOT_COMPLETED", a.packageName)
                    == PackageManager.PERMISSION_GRANTED;
            boolean check = !system && (days < 0 || days >= 14);
            int score = (check ? 100 : 0) + services * 10 + (exempt ? 5 : 0) + (boot ? 1 : 0);
            String text = (check ? "[İNCELE] " : "") + label(a)
                    + "\n" + (system ? "Sistem" : "Kullanıcı uygulaması")
                    + " | son kullanım: " + (days < 0 ? "kayıt yok" : days + " gün önce")
                    + " | çalışan servis: " + services
                    + (exempt ? " | pil kısıtlamasından muaf" : "")
                    + (boot ? " | açılışta başlayabilir" : "");
            found.add(new Object[]{score, new Row(text, a.packageName)});
        }
        found.sort((x, y) -> (int) y[0] - (int) x[0]);
        for (Object[] f : found) out.add((Row) f[1]);
    }

    Uri saveReport() throws Exception {
        PackageManager pm = getPackageManager();
        StringBuilder b = new StringBuilder("PIL İZLEYİCİ RAPORU\n" + new Date() + "\n"
                + Build.MANUFACTURER + " " + Build.MODEL + " Android " + Build.VERSION.RELEASE + "\n"
                + "Şarj: %" + getSystemService(BatteryManager.class).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) + "\n");
        int[] tabIds = {8, 0, 5, 6, 7};
        for (int t : tabIds) {
            b.append("\n=== ").append(tabs[t]).append(" ===\n");
            List<Row> out = new ArrayList<>();
            try { collect(t, out); } catch (Exception e) { out.add(new Row("Hata: " + e, null)); }
            for (Row r : out) b.append(r.text.replace('\n', ' ')).append('\n');
        }
        b.append("\n=== Paket kimlikleri ===\n");
        for (ApplicationInfo a : pm.getInstalledApplications(0))
            b.append(a.uid).append(' ').append(a.packageName).append('\n');
        String[] services = {"battery", "batterystats --charged", "power", "deviceidle", "cpuinfo",
                "alarm", "jobscheduler", "activity services", "activity processes", "meminfo", "procstats --hours 12"};
        for (String name : services) {
            b.append("\n=== dumpsys ").append(name).append(" ===\n");
            try { b.append(full(name)); } catch (Exception e) { b.append("Hata: ").append(e).append('\n'); }
        }
        b.append("\n=== Saatlik kayıtlar ===\n");
        SnapshotJob.record(this);
        try (BufferedReader r = new BufferedReader(new InputStreamReader(
                new FileInputStream(new File(getFilesDir(), "gecmis.txt")), "UTF-8"))) {
            String line;
            while ((line = r.readLine()) != null) b.append(line).append('\n');
        }
        String text = b.toString().replaceAll("[\\w.+-]+@[\\w-]+(\\.[A-Za-z]{2,})+", "[e-posta]");
        ContentValues values = new ContentValues();
        values.put("_display_name", "pil-raporu-" + System.currentTimeMillis() + ".txt");
        values.put("mime_type", "text/plain");
        Uri uri = getContentResolver().insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
        try (OutputStream o = getContentResolver().openOutputStream(uri)) { o.write(text.getBytes("UTF-8")); }
        return uri;
    }

    String full(String args) throws Exception {
        if (checkSelfPermission("android.permission.DUMP") != PackageManager.PERMISSION_GRANTED)
            return "DUMP izni yok\n";
        java.lang.Process p = new ProcessBuilder(("/system/bin/dumpsys " + args).split(" "))
                .redirectErrorStream(true).start();
        StringBuilder b = new StringBuilder();
        boolean cut = false;
        try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
            String line;
            while ((line = r.readLine()) != null) {
                // batterystats: uzun geçmişi at, özet istatistikleri tut
                if (line.startsWith("Statistics since")) b.setLength(0);
                if (b.length() < 600_000) b.append(line).append('\n'); else cut = true;
            }
        }
        if (cut) b.append("[KESİLDİ]\n");
        return b.toString();
    }
}
