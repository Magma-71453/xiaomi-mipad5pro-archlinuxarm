package org.elish.osswitch;

import android.app.Activity;
import android.app.AlertDialog;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.List;

public class MainActivity extends Activity {
    private TextView statusText;
    private TextView detailText;
    private TextView logText;
    private Button btnLinux;
    private Button btnFastboot;
    private Button btnRootCheck;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private boolean busy = false;

    private static final int C_TEXT = Color.rgb(241, 245, 249);
    private static final int C_MUTED = Color.rgb(148, 163, 184);
    private static final int C_CARD = Color.argb(235, 30, 41, 59);

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        ScrollView sv = new ScrollView(this);
        GradientDrawable bg = new GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                new int[]{Color.rgb(15, 23, 42), Color.rgb(19, 78, 74)});
        sv.setBackground(bg);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(24);
        root.setPadding(pad, dp(36), pad, pad);
        sv.addView(root);

        TextView title = new TextView(this);
        title.setText("双系统切换");
        title.setTextColor(C_TEXT);
        title.setTextSize(32);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView subtitle = new TextView(this);
        subtitle.setText("Mi Pad 5 Pro · MIUI ↔ Arch Linux 一键互切");
        subtitle.setTextColor(C_MUTED);
        subtitle.setTextSize(15);
        LinearLayout.LayoutParams sp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        sp.setMargins(0, dp(6), 0, dp(24));
        root.addView(subtitle, sp);

        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(pad, pad, pad, pad);
        GradientDrawable cardBg = rounded(C_CARD, 28, Color.rgb(45, 212, 191), 2);
        card.setBackground(cardBg);

        statusText = new TextView(this);
        statusText.setTextColor(C_TEXT);
        statusText.setTextSize(22);
        statusText.setTypeface(Typeface.DEFAULT_BOLD);
        card.addView(statusText);

        detailText = new TextView(this);
        detailText.setTextColor(C_MUTED);
        detailText.setTextSize(15);
        detailText.setPadding(0, dp(10), 0, 0);
        card.addView(detailText);
        root.addView(card);

        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(76));
        bp.setMargins(0, dp(24), 0, 0);

        btnLinux = makeButton("一键切换到 Arch Linux (b 槽)", Color.rgb(20, 184, 166), Color.WHITE);
        btnLinux.setLayoutParams(bp);
        btnLinux.setOnClickListener(v -> confirmSwitch());
        root.addView(btnLinux, bp);

        LinearLayout.LayoutParams bp2 = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(60));
        bp2.setMargins(0, dp(16), 0, 0);
        btnFastboot = makeButton("重启进入 Fastboot 刷机模式", Color.rgb(51, 65, 85), C_TEXT);
        btnFastboot.setTextSize(15);
        btnFastboot.setOnClickListener(v -> confirmFastboot());
        root.addView(btnFastboot, bp2);
        btnFastboot.setLayoutParams(bp2);

        LinearLayout.LayoutParams bp3 = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(56));
        bp3.setMargins(0, dp(14), 0, 0);
        btnRootCheck = makeButton("检测 Magisk root 权限状态", Color.rgb(30, 41, 59), C_MUTED);
        btnRootCheck.setTextSize(14);
        btnRootCheck.setOnClickListener(v -> checkRoot());
        root.addView(btnRootCheck, bp3);
        btnRootCheck.setLayoutParams(bp3);

        logText = new TextView(this);
        logText.setTextColor(C_MUTED);
        logText.setTextSize(13);
        logText.setTypeface(Typeface.MONOSPACE);
        logText.setPadding(0, dp(20), 0, 0);
        root.addView(logText);

        setContentView(sv);
        refreshUi();
    }

    private void refreshUi() {
        String slot = prop("ro.boot.slot_suffix");
        String build = prop("ro.build.version.incremental");
        if ("_a".equals(slot)) {
            statusText.setText("当前系统：Android (MIUI)");
            detailText.setText("当前启动槽：_a（Android）\nMIUI 版本：" + build + "\n目标下一系统：b 槽（Arch Linux GNOME）");
        } else {
            statusText.setText("当前系统槽位：" + slot);
            detailText.setText("当前槽位：" + slot);
        }
        logText.setText("");
    }

    private static String prop(String name) {
        try {
            Process p = Runtime.getRuntime().exec(new String[]{"getprop", name});
            BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()));
            String s = r.readLine();
            p.waitFor();
            return s == null ? "" : s.trim();
        } catch (Exception e) {
            return "?";
        }
    }

    private Button makeButton(String text, int color, int textColor) {
        Button b = new Button(this);
        b.setText(text);
        b.setTextColor(textColor);
        b.setTextSize(18);
        b.setTypeface(Typeface.DEFAULT_BOLD);
        b.setAllCaps(false);
        b.setBackground(rounded(color, 22, 0, 0));
        b.setGravity(Gravity.CENTER);
        return b;
    }

    private GradientDrawable rounded(int color, int radiusPx, int strokeColor, int strokeWidth) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(radiusPx);
        if (strokeWidth > 0) d.setStroke(strokeWidth, strokeColor);
        return d;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private void confirmSwitch() {
        if (busy) return;
        new AlertDialog.Builder(this)
                .setTitle("切换到 Arch Linux？")
                .setMessage("将设置 b 槽（Linux）为启动槽，校验回读无误后自动重启进入 GNOME 桌面。无需电脑、无需按电源键。\n\n请先保存正在编辑的内容。")
                .setNegativeButton("取消", null)
                .setPositiveButton("立即切换", (d, w) -> startSwitchLinux())
                .show();
    }

    private void confirmFastboot() {
        if (busy) return;
        new AlertDialog.Builder(this)
                .setTitle("进入 Fastboot？")
                .setMessage("平板将重启进入 FASTBOOT 引导器模式（不会修改槽位）。")
                .setNegativeButton("取消", null)
                .setPositiveButton("进入 Fastboot", (d, w) -> runBg(() -> {
                    Res r = root("reboot bootloader", 15);
                    if (!r.ok) postLog("进入 fastboot 失败：" + r.text);
                }))
                .show();
    }

    private void startSwitchLinux() {
        setBusy(true, "正在准备切换工具…");
        runBg(() -> {
            Res copy = installHelper();
            if (!copy.ok) {
                postError("准备工具失败", copy.text);
                return;
            }
            postLog("通过官方 BootControl HAL 请求切换到 b 槽 (slot 1)…");
            Res s = root("/data/local/tmp/.elish-bootctl set-active-boot-slot 1", 30);
            postLog("HAL 返回：\n" + s.text + "\nrc=" + s.code);
            if (!s.ok) {
                postError("切换启动槽失败（HAL 拒绝）", s.text);
                return;
            }
            Res chk = root("/data/local/tmp/.elish-bootctl get-suffix 1", 15);
            Res chkCur = root("/data/local/tmp/.elish-bootctl get-current-slot", 15);
            postLog("校验：slot1 后缀=" + chk.text.trim() + "，当前槽=" + chkCur.text.trim());
            root("rm -f /data/local/tmp/.elish-bootctl", 5);
            if (!chk.ok || !chk.text.trim().endsWith("_b")) {
                postError("启动槽校验异常，已安全中止重启",
                        "slot 1 后缀不是 _b，未执行重启。\n" + chk.text);
                return;
            }
            postLog("BootControl HAL 已确认切换到 b 槽（Linux）！2 秒后自动重启进入 GNOME…");
            try { Thread.sleep(2000); } catch (InterruptedException ignored) {}
            root("reboot", 15);
            try { Thread.sleep(10000); } catch (InterruptedException ignored) {}
            postLog("重启命令已发送。如果屏幕未变化请手动按电源键。 ");
        });
    }

    private Res installHelper() {
        try {
            File out = new File(getFilesDir(), "bootctl");
            InputStream in = getAssets().open("bootctl");
            OutputStream os = new FileOutputStream(out);
            byte[] buf = new byte[65536];
            int n;
            long total = 0;
            while ((n = in.read(buf)) != -1) {
                os.write(buf, 0, n);
                total += n;
            }
            os.close();
            in.close();
            out.setExecutable(true, false);
            out.setReadable(true, false);
            // Copy into /data/local/tmp so root SELinux domain can exec it cleanly.
            String sh = "cp '" + out.getAbsolutePath() + "' /data/local/tmp/.elish-bootctl"
                    + " && chmod 755 /data/local/tmp/.elish-bootctl"
                    + " && ls -l /data/local/tmp/.elish-bootctl";
            return root(sh, 20);
        } catch (Exception e) {
            return Res.fail(e.toString());
        }
    }

    private void checkRoot() {
        setBusy(true, "检测 Magisk su 中…");
        runBg(() -> {
            String su = findSu();
            if (su == null) {
                postError("未找到可用的 su", "请确认 Magisk 已正确安装并授予本应用 root 权限。");
                return;
            }
            Res r = root("id", 20);
            postLog("su 路径：" + su + "\n返回：" + r.text);
            if (!r.text.contains("uid=0")) {
                postError("未获得 root 权限", r.text);
            } else {
                ui.post(() -> Toast.makeText(MainActivity.this, "Root 权限正常！", Toast.LENGTH_SHORT).show());
            }
        });
    }

    private String findSu() {
        String[] cands = {"su", "/system/bin/su", "/product/bin/su", "/debug_ramdisk/su"};
        for (String c : cands) {
            Res r = exec(new String[]{c, "-c", "id"}, 6);
            if (r.ok && r.text.contains("uid=0")) return c;
        }
        return null;
    }

    private Res root(String shellCmd, int timeoutSec) {
        String su = findSu();
        if (su == null) return Res.fail("su 不可用或未授权（请先在 Magisk 中授予权限）");
        return exec(new String[]{su, "-c", shellCmd}, timeoutSec);
    }

    private Res exec(String[] argv, int timeoutSec) {
        try {
            ProcessBuilder pb = new ProcessBuilder(argv);
            pb.redirectErrorStream(true);
            Process p = pb.start();
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            Thread reader = new Thread(() -> {
                try {
                    InputStream is = p.getInputStream();
                    byte[] b = new byte[8192];
                    int n;
                    while ((n = is.read(b)) != -1) bos.write(b, 0, n);
                } catch (Exception ignored) {}
            });
            reader.setDaemon(true);
            reader.start();
            long end = System.currentTimeMillis() + timeoutSec * 1000L;
            while (true) {
                try {
                    int code = p.exitValue();
                    reader.join(2000);
                    return new Res(code == 0, code, bos.toString("UTF-8").trim());
                } catch (IllegalThreadStateException e) {
                    if (System.currentTimeMillis() > end) {
                        p.destroy();
                        return Res.fail("命令超时 (" + timeoutSec + "s)");
                    }
                    Thread.sleep(120);
                }
            }
        } catch (Exception e) {
            return Res.fail(e.toString());
        }
    }

    private void runBg(Runnable r) {
        new Thread(r, "elish-switch-bg").start();
    }

    private void setBusy(boolean b, String msg) {
        busy = b;
        ui.post(() -> {
            btnLinux.setEnabled(!b);
            btnFastboot.setEnabled(!b);
            btnRootCheck.setEnabled(!b);
            btnLinux.setAlpha(b ? 0.55f : 1.0f);
            logText.setText(msg);
        });
    }

    private void postLog(String s) {
        ui.post(() -> logText.setText(logText.getText() + "\n\n" + s));
    }

    private void postError(String title, String detail) {
        ui.post(() -> {
            busy = false;
            btnLinux.setEnabled(true);
            btnFastboot.setEnabled(true);
            btnRootCheck.setEnabled(true);
            btnLinux.setAlpha(1.0f);
            logText.setText(detail);
            new AlertDialog.Builder(MainActivity.this)
                    .setTitle(title)
                    .setMessage(detail)
                    .setPositiveButton("知道了", null)
                    .show();
        });
    }

    private static class Res {
        final boolean ok;
        final int code;
        final String text;
        Res(boolean ok, int code, String text) { this.ok = ok; this.code = code; this.text = text; }
        static Res fail(String t) { return new Res(false, -1, t); }
    }

}
