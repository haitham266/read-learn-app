import re, os
man = 'android/app/src/main/AndroidManifest.xml'
t = open(man, encoding='utf8').read()
if 'android.permission.INTERNET' not in t:
    t = re.sub(r'(<manifest[^>]*>)', r'\1\n    <uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>', t, count=1)
assert 'android.permission.INTERNET' in t
if 'android.permission.RECORD_AUDIO' not in t:
    t = t.replace('<uses-permission android:name="android.permission.INTERNET"/>', '<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.RECORD_AUDIO"/>', 1)
assert 'android.permission.RECORD_AUDIO' in t
t = re.sub(r'android:label="[^"]*"', 'android:label="اقرأ وتعلّم"', t, count=1)
q = '<queries><intent><action android:name="android.intent.action.TTS_SERVICE"/></intent></queries>'
if '<queries>' in t:
    t = t.replace('<queries>', '<queries><intent><action android:name="android.intent.action.TTS_SERVICE"/></intent>', 1)
else:
    t = t.replace('</manifest>', '    ' + q + '\n</manifest>')
v = '<intent><action android:name="android.intent.action.VIEW"/><data android:scheme="https"/></intent>'
if v not in t:
    t = t.replace('</queries>', v + '</queries>', 1)
assert 'android.intent.action.VIEW' in t
open(man, 'w', encoding='utf8').write(t)

g = 'android/app/build.gradle.kts'
s = open(g, encoding='utf8').read()
if 'minSdk = flutter.minSdkVersion' in s:
    s = s.replace('minSdk = flutter.minSdkVersion', 'minSdk = 23')
s += '\ndependencies {\n    implementation("com.tom-roush:pdfbox-android:2.0.27.0")\n}\n'
open(g, 'w', encoding='utf8').write(s)

d = 'android/app/src/main/kotlin/com/haitham/readlearn'
os.makedirs(d, exist_ok=True)
open(d + '/MainActivity.kt', 'w', encoding='utf8').write('''package com.haitham.readlearn

import android.os.Handler
import android.os.Looper
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PDFBoxResourceLoader.init(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "readlearn/pdf").setMethodCallHandler { call, result ->
            if (call.method == "extract") {
                val path = call.argument<String>("path")!!
                val out = call.argument<String>("out")!!
                Thread {
                    try {
                        val doc = PDDocument.load(File(path))
                        val n = doc.numberOfPages
                        val w = File(out).bufferedWriter()
                        var p = 1
                        while (p <= n) {
                            val e = minOf(p + 14, n)
                            val st = PDFTextStripper()
                            st.startPage = p
                            st.endPage = e
                            st.pageEnd = "\\u000c"
                            w.write(st.getText(doc))
                            p = e + 1
                        }
                        w.close()
                        doc.close()
                        Handler(Looper.getMainLooper()).post { result.success(n) }
                    } catch (ex: Throwable) {
                        Handler(Looper.getMainLooper()).post { result.error("pdf", ex.toString(), null) }
                    }
                }.start()
            } else result.notImplemented()
        }
    }
}
''')

s = open(g, encoding='utf8').read()
import re as _re
s = _re.sub(r'(buildTypes\s*\{\s*release\s*\{)', r'\1\n            isMinifyEnabled = false\n            isShrinkResources = false', s, count=1)
open(g, 'w', encoding='utf8').write(s)

rb = 'android/build.gradle.kts'
r = open(rb, encoding='utf8').read()
fix = '''subprojects {
    afterEvaluate {
        if (project.hasProperty("android")) {
            project.extensions.configure<com.android.build.gradle.BaseExtension>("android") {
                compileSdkVersion(36)
            }
        }
    }
}

'''
i = r.index('subprojects {')
r = r[:i] + fix + r[i:]
open(rb, 'w', encoding='utf8').write(r)

# launcher icon
import shutil, glob
res = 'android/app/src/main/res'
for dd in glob.glob(res + '/mipmap-anydpi*'):
    shutil.rmtree(dd)
for dd in glob.glob('tool/icons/mipmap-*'):
    dst = os.path.join(res, os.path.basename(dd))
    os.makedirs(dst, exist_ok=True)
    shutil.copy(dd + '/ic_launcher.png', dst + '/ic_launcher.png')
print('MANIFEST:', open(man, encoding='utf8').read()[:600])
