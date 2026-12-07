import re, glob, pathlib

# ---- Manifest ----
m = pathlib.Path('android/app/src/main/AndroidManifest.xml')
s = m.read_text(encoding='utf-8')
if 'xmlns:tools' not in s:
    s = s.replace('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ', 1)
perms = '''<uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.PACKAGE_USAGE_STATS" tools:ignore="ProtectedPermissions"/>
    <uses-permission android:name="android.permission.QUERY_ALL_PACKAGES" tools:ignore="QueryAllPackagesPermission"/>
    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>
    '''
s = s.replace('<application', perms + '<application', 1)
provider = '''<provider android:name="androidx.core.content.FileProvider"
            android:authorities="com.speedmon.appspeed.fileprovider"
            android:exported="false" android:grantUriPermissions="true">
            <meta-data android:name="android.support.FILE_PROVIDER_PATHS" android:resource="@xml/file_paths"/>
        </provider>
        '''
s = s.replace('</application>', provider + '</application>', 1)
s = re.sub(r'android:label="[^"]*"', 'android:label="سرعة التطبيقات"', s, count=1)
m.write_text(s, encoding='utf-8')

# ---- Gradle: minSdk 23 + fixed signing key ----
for g in glob.glob('android/app/build.gradle*'):
    p = pathlib.Path(g)
    t = p.read_text(encoding='utf-8')
    t = t.replace('flutter.minSdkVersion', '23')
    if g.endswith('.kts'):
        block = '''signingConfigs {
        create("release") {
            storeFile = file("release.jks")
            storePassword = "AppSpeed2026"
            keyAlias = "appspeed"
            keyPassword = "AppSpeed2026"
        }
    }
    buildTypes {'''
        t = re.sub(r'signingConfig\s*=\s*signingConfigs\.(getByName\("debug"\)|debug)',
                   'signingConfig = signingConfigs.getByName("release")', t)
    else:
        block = '''signingConfigs {
        release {
            storeFile file("release.jks")
            storePassword "AppSpeed2026"
            keyAlias "appspeed"
            keyPassword "AppSpeed2026"
        }
    }
    buildTypes {'''
        t = re.sub(r'signingConfig\s*=?\s*signingConfigs\.debug',
                   'signingConfig = signingConfigs.release', t)
    t = t.replace('buildTypes {', block, 1)
    p.write_text(t, encoding='utf-8')
