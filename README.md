# emu-ci — مسار واحد: إمولاتور أندرويد ← تثبيت APK ← فتح التطبيق ← لقطة شاشة PNG

مشروع بنية تحتية، مش تطبيق. أي تطبيق (المصحف، matube، غيره) بيتحقق بنفس المسار ده.

## ليه GitHub Actions ومش إمولاتور محلي

البيئة اللي بنشتغل فيها ملهاش `/dev/kvm` (ولا vmx/svm في المعالج)، و١ CPU و١–٢ جيجا رام.
إمولاتور أندرويد على qemu من غير KVM على الجهاز ده مش عملي (إقلاع ٣٠–٦٠ دقيقة على الأقل، وغالبًا OOM).
الـrunners بتاعة `ubuntu-latest` على GitHub عندها `/dev/kvm` فعليًا — ده المسار الوحيد المجاني اللي بيشتغل.
المستودع public فالدقايق مش محسوبة (المستودعات private خلّصت الـ٢٠٠٠ دقيقة في ٤ ديسمبر).

## المسار الواحد (workflow واحد)

`.github/workflows/emu-shot.yml`

١. **KVM** — قاعدة udev بتفتح `/dev/kvm` (المطلوبة على runners).
٢. **تنزيل الـAPK** من `apk_url`، مع تحقق SHA-256 لو اتبعت.
٣. **التوقيع** — لو الـAPK موقّع بيتثبت زي ما هو. لو مش موقّع (زي builds المصحف اللي بتطلع من الـCI): `zipalign` + توقيع بمفتاح debug مولّد جوه الـrun. ده للإمولاتور بس، مش للنشر.
٤. **استخراج الباكدج والاكتيفيتي** من المانيفست بـ`aapt2 dump badging` (أو من الـinputs).
٥. **الإمولاتور**: api 33، x86_64، google_apis، pixel_5، رام ٣٠٧٢، `-gpu swiftshader_indirect -no-window -no-snapshot -noaudio -no-boot-anim`. كل نداء adb محدود بـ`timeout 20` (ما عدا install ٣٠٠ث)، وفيه poll للإقلاع بسقف ٩٠ poll × ٥ث = ٧.٥ دقيقة، وبعده يفشل بصوت عالي بدل ما يعلّق.
٦. **install -r -g → am start -W → sleep → screencap -p** + `uiautomator dump` (نص الشاشة) + ٥٠٠ سطر logcat.
٧. **فحص إن اللقطة فريم حقيقي**: `identify` بيطبع المقاس ومتوسط السطوع والانحراف المعياري وعدد الألوان؛ لو `sd < 0.02` (شاشة سودا/فاضية) الـrun بيفشل. "التست عدّى" مش دليل — الصورة هي الدليل.
٨. **نشر اللقطات جوه المستودع** (`shots/`) — فبتتقرأ بـ`curl` عادي من غير أي توكن، وبتفضل موجودة بعد ما الـrun يخلص (الـartifacts بتتمسح بعد ٩٠ يوم وبتطلب تسجيل دخول).
٩. طباعة `TOTAL_SECONDS` في الآخر.

## إزاي تشغّله

```bash
T="$(cat /home/sandbox/.vault/github-token-agent-app-builds-30-days-repo-workflow-087399/password)"
curl -sS -X POST -H "Authorization: Bearer $T" -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/mahmmudbasha2014-boop/emu-ci/actions/workflows/emu-shot.yml/dispatches \
  -d '{"ref":"main","inputs":{"apk_url":"https://…/app.apk","shot_name":"mushaf280","wait_seconds":"20"}}'
```

التوكن من الـvault: `GitHub token (agent app builds, 30 days, repo+workflow)` — بيتحوّل لملف بـ`tools vault write-file --key password --name "GitHub token (agent app builds, 30 days, repo+workflow)" --return-channel app_chat`.

### الـinputs

| input | required | معناه |
|---|---|---|
| `apk_url` | أيوه | لينك مباشر للـAPK (لازم يفتح من غير كوكيز) |
| `apk_sha256` | لا | لو اتبعت، الـrun بيفشل لو الملف مختلف |
| `package` | لا | اسم الباكدج، فاضي = يتقرأ من المانيفست |
| `activity` | لا | الاكتيفيتي، فاضي = يتقرأ من المانيفست |
| `wait_seconds` | لا | ثواني انتظار بعد الفتح قبل اللقطة (افتراضي ١٢) |
| `api_level` | لا | مستوى أندرويد في الإمولاتور (افتراضي ٣٥). ٣٥ لازم لأي APK فيه مكتبات arm64 بس |
| `private_source` | لا | `true` = الـAPK في ريبو خاص، والتنزيل بيمشي بـ`Authorization` من الـsecret `APK_TOKEN` |
| `probe` | لا | `true` (افتراضي) = بعد اللقطة يطلّع شجرة بيانات التطبيق، عدّ الصفحات، هاش الحزمة على الجهاز، ولوج التطبيق بالـPID |
| `shot_name` | لا | اسم الـrun، بيدخل في أسماء الملفات |

### APK في ريبو خاص (مش عايزينه يبقى علني)

الـ`emu-ci` نفسه public (عشان الدقايق)، بس الـAPK ممكن يفضل خاص:

1. ارفع الـAPK كـrelease asset في ريبو **خاص** — المستخدم هنا `mahmmudbasha2014-boop/apk-staging` (private، فيه release تجريبي `test-private`).
2. الـsecret `APK_TOKEN` في `emu-ci` فيه توكن بيقرا الريبو الخاص (repo scope). الـworkflow بيبعته كـheader، وcurl بيرميه لوحده على الـredirect لـ`objects.githubusercontent.com` فالتوكن مابيوصلش لطرف تالت.
3. نادي الـworkflow بـ`"private_source":"true"`.

اتأكدت إن الـasset مش متاح من غير توكن: طلب مجهول على اللينك بيرجع **404**.

**مصيدة مهمة:** رابط `github.com/<owner>/<repo>/releases/download/<tag>/<file>` بيرجع **404 على الريبو الخاص حتى لو معاك توكن سليم**. الـassets الخاصة بتتخدم من الـAPI بس:
`https://api.github.com/repos/<owner>/<repo>/releases/assets/<id>` مع `Authorization` + `Accept: application/octet-stream`.
الـworkflow بيحل ده لوحده: لو الـ`apk_url` على شكل `releases/download` بيدوّر على الـasset id الأول ويجيب من الـAPI.

**ملاحظة مهمة عن `mushaf-apk`**: الريبو ده **public** فعلًا (اتأكدت من الـAPI: `private=false`)، وفيه APKs المصحف 2.0.5 لحد 2.4.3 منشورة. فرفع 2.8.0 هناك مش بيكشف حاجة جديدة — لكن لو المطلوب إنه يفضل خاص، استخدم `apk-staging`.

### الـoutputs

- `shots/<shot_name>-<run_id>-01_launch.png` — اللقطة
- `shots/<shot_name>-<run_id>-ui.xml` — شجرة الواجهة (نص الشاشة الحقيقي)
- `shots/<shot_name>-<run_id>-logcat.txt` — ٥٠٠ سطر لوج
- الـraw: `https://raw.githubusercontent.com/mahmmudbasha2014-boop/emu-ci/main/shots/<file>`
- artifact بنفس الاسم على صفحة الـrun

## الأرقام المقاسة

(بتتحدث بعد كل run — آخر تحديث ٢٦ ديسمبر ٢٠٢٦)

| run | التطبيق | تفصيل | الإجمالي | النتيجة |
|---|---|---|---|---|
| [51925263716](https://github.com/mahmmudbasha2014-boop/emu-ci/actions/runs/51925263716) | mushaf 2.7.0 **unsigned** (CI وقّعه بـdebug) · api 33 | تنزيل صورة النظام ٦٥ث · إقلاع الإمولاتور ١٠٧ث · تثبيت+فتح+انتظار ٥٠ث | **٢٧٤ ث = ٤:٣٤** | نجاح · لقطة ١٠٨٠×٢٣٤٠ · sd=٠.٢٨ |
| [51925933382](https://github.com/mahmmudbasha2014-boop/emu-ci/actions/runs/51925933382) | matube 1.22 (arm64-only) · api 35 | نفس المراحل، صورة أندرويد ١٥ | **~٢٧٠ ث** | نجاح · sd=٠.٠٨ (واجهة داكنة) · ٥١٠٩ لون |
| [51926658962](https://github.com/mahmmudbasha2014-boop/emu-ci/actions/runs/51926658962) | adhkari 3.2 من **ريبو خاص** (`apk-staging`) · api 35 | حل الـasset عن طريق الـAPI + تنزيل بتوكن | **٢١٦ ث = ٣:٣٦** | نجاح · sd=٠.٢٧ · ٥٦١١ لون |

| [51931923703](https://github.com/mahmmudbasha2014-boop/emu-ci/actions/runs/51931923703) | mushaf 2.8.3-debug (97.5 MB، من ريبو خاص) · api 35 · probe | فك ٩١ ميجا جوّه التطبيق + ٦٠٤ صفحة | **٢٠٨ ث = ٣:٢٨** | نجاح · صفحة الفاتحة مرسومة · ٩٬٩٨٤ لون |

**api 33 مابيشغّلش أي APK فيه مكتبات arm64 بس** — matube مثال، بيرفض بـ`INSTALL_FAILED_NO_MATCHING_ABIS`. api 35 (أندرويد ١٥) بيحوّل arm64 فبيشتغل.

أول run على api level جديد بيطول ~دقيقة زيادة (تنزيل صورة النظام). الـruns اللي بعدها على نفس الـimage بتستغل الـcache.

`shots/mushaf270u-51925263716-01_launch.png` — التطبيق فاتح على شاشة «تنزيل صفحات المصحف ٥٢٪» وفيها الهيدر (سورة الفاتحة / الجزء الأول)، دروب-داون القارئ، شريط العلامات الخمسة، والشريط السفلي. فريم حقيقي، مش «التست عدّى».

## الـprobe — الأدلة اللي بتتطلع مع كل لقطة

مع كل run (لو `probe: true`):
- `-probe.txt`: شجرة `/data/data/<pkg>`، عدّ `p*.webp`، `du`/`ls` لـ`files/`، و**هاش كل ملف كتبه التطبيق** (بما فيها `cache/pack/*`)، و**هاش الحزمة من جوّه الـbase.apk المثبَّت على الجهاز** (سحب + فك + لزق + sha256).
- `-applog.txt`: لوج التطبيق مفلتر بالـPID (مش لوج النظام).
- `-ui.xml`: نص الشاشة الحقيقي من `uiautomator dump`.

الـprobe بيبدأ بـ`adb root` (شغال على صور `google_apis`)، فالـrun بيقدر يقرا داتا التطبيق من غير ما التطبيق يبقى debuggable.

## العقبات اللي اتحلت (متكررة، متشيلهاش)

1. **KVM مش مفتوح** → قاعدة udev + `udevadm trigger` قبل خطوة الإمولاتور.
2. **`/dev/kvm` مش موجود أصلًا** → مفيش إمولاتور محلي في البيئة دي؛ الحل هو runner بـKVM.
3. **AVD في مسار غير افتراضي** (`.config/.android/avd`) → المسار ده بيكسر `android-emulator-runner`. الإعداد هنا مابيلمس مسار الـAVD، وبيتعامل معاه الـaction نفسه.
4. **خطوة الإقلاع بتعلّق** → كل نداء adb بـ`timeout 20`، poll بسقف ٧.٥ دقيقة، `timeout-minutes: 30` على الـjob.
5. **APK غير موقّع مش بيتثبت** → `zipalign` + توقيع debug جوه الـCI.
6. **لقطة سودا بتعدّي على أنها نجاح** → فحص الانحراف المعياري، وفشل صريح لو الشاشة فاضية.
7. **`: ` جوه اسم الـstep بيكسر YAML** → أي اسم فيه نقطتين لازم يتكتب بين علامات تنصيص.
8. **سكربت الـaction بيتنفّذ سطر سطر بـ`/usr/bin/sh`** — مش bash. أي `for` أو متغير بيتكسر. عشان كده كل المنطق في `ci/emu-shot.sh` والـaction بينادي `bash ci/emu-shot.sh` بس.
9. **APK فيه مكتبات arm64 بس مش بيتثبت على صورة x86_64** (`INSTALL_FAILED_NO_MATCHING_ABIS`) → استخدم `api_level: 35` (صورة أندرويد ١٥ بتحوّل arm64). matube 1.21 و1.22 الاتنين arm64-only، فمابيشتغلوش على ٣٣.

## الحدود — اللي المسار ده مابيثبتوش

- لقطة واحدة بتثبت إن التطبيق **فتح ورسم**. مابتثبتش سلاسة الفيديو، ولا الـpinch-zoom، ولا إشعارات MIUI على شاشة القفل، ولا سلوك على جهاز حقيقي.
- مفيش تفاعل (taps) في النسخة دي — لقطة بعد الفتح بس. التفاعل بيتضاف كسكربت جوه الـ`script:` لما نحتاجه.
- المستودع public، فاللقطات اللي بتتنشر فيه مكشوفة. مفيش داتا شخصية في لقطات التطبيقات، بس خد بالك قبل ما ترفع لقطة فيها محتوى خاص.
