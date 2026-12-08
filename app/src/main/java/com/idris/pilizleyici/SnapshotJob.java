package com.idris.pilizleyici;

import android.app.job.*;
import android.content.*;
import android.content.pm.ApplicationInfo;
import android.os.BatteryManager;
import java.io.*;
import java.util.*;

public class SnapshotJob extends JobService {
    @Override public boolean onStartJob(JobParameters params) {
        new Thread(() -> { record(this); jobFinished(params, false); }).start();
        return true;
    }

    @Override public boolean onStopJob(JobParameters params) { return false; }

    static synchronized void trackRemoved(Context c, StringBuilder b) {
        Set<String> now = new HashSet<>();
        for (ApplicationInfo a : c.getPackageManager().getInstalledApplications(0)) now.add(a.packageName);
        SharedPreferences prefs = c.getSharedPreferences("paketler", MODE_PRIVATE);
        for (String old : prefs.getStringSet("liste", new HashSet<>()))
            if (!now.contains(old)) b.append(new Date()).append(" SİLİNMİŞ: ").append(old).append('\n');
        prefs.edit().putStringSet("liste", now).apply();
    }

    static synchronized void record(Context c) {
        StringBuilder b = new StringBuilder();
        b.append("\n--- ").append(new Date()).append(" şarj %")
         .append(c.getSystemService(BatteryManager.class).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)).append('\n');
        trackRemoved(c, b);
        String[][] queries = {{"power", "_WAKE_LOCK"}, {"activity services", "* ServiceRecord{"}, {"cpuinfo", "%"}};
        for (String[] q : queries) {
            try {
                java.lang.Process p = new ProcessBuilder(("/system/bin/dumpsys " + q[0]).split(" "))
                        .redirectErrorStream(true).start();
                try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
                    String line;
                    int n = 0;
                    while ((line = r.readLine()) != null)
                        if (line.contains(q[1]) && n++ < 60) b.append(line.trim()).append('\n');
                }
            } catch (IOException e) { b.append("Hata: ").append(e).append('\n'); }
        }
        File file = new File(c.getFilesDir(), "gecmis.txt");
        // dosya çok büyürse baştan başla
        try (Writer w = new OutputStreamWriter(new FileOutputStream(file, file.length() < 500_000), "UTF-8")) {
            w.write(b.toString());
        } catch (IOException ignored) {}
    }
}
