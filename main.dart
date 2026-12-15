
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.khutba.audio',
    androidNotificationChannelName: 'تشغيل الخطب',
    androidNotificationOngoing: true,
  );

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  bool isDarkMode = true;
  double fontSize = 16;

  @override
  void initState() {
    super.initState();
    loadSettings();
  }

  Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();

    setState(() {
      isDarkMode = prefs.getBool('isDarkMode') ?? true;
      fontSize = prefs.getDouble('fontSize') ?? 16;
    });
  }
  Future<void> saveDarkMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isDarkMode', value);
  }

  Future<void> saveFontSize(double value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('fontSize', value);
  }
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'مكتبة الشيخ محمد أحمد الهادي الكرار',
      theme: ThemeData(
        brightness: isDarkMode ? Brightness.dark : Brightness.light,
        scaffoldBackgroundColor:
        isDarkMode ? const Color(0xFF10213A) : const Color(0xFFF7F3EC),
        useMaterial3: true,
      ),
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(fontSize / 16),
          ),
          child: child!,
        );
      },
      home: HomePage(
        isDarkMode: isDarkMode,
        fontSize: fontSize,
        onDarkModeChanged: (value) {
          setState(() {
            isDarkMode = value;
          });
          saveDarkMode(value);
        },
        onFontSizeChanged: (value) {
          setState(() {
            fontSize = value;
          });
          saveFontSize(value);
        },
      ),
    );
  }
}


class HomePage extends StatefulWidget {
  final bool isDarkMode;
  final double fontSize;
  final ValueChanged<bool> onDarkModeChanged;
  final ValueChanged<double> onFontSizeChanged;

  const HomePage({
    super.key,
    required this.isDarkMode,
    required this.fontSize,
    required this.onDarkModeChanged,
    required this.onFontSizeChanged,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}
class _HomePageState extends State<HomePage> {
  static const Color navy = Color(0xFF10213A);
  static const Color navyLight = Color(0xFF172B45);
  static const Color gold = Color(0xFFC6A15B);
  static const Color ivory = Color(0xFFF7F3EC);

  final GlobalKey<ScaffoldState> _scaffoldKey =
  GlobalKey<ScaffoldState>();

  final AudioPlayer player = AudioPlayer();
  StreamSubscription<List<ConnectivityResult>>? connectivitySubscription;
  final TextEditingController searchController =
  TextEditingController();

  List<Map<String, dynamic>> materials = [];
  List<Map<String, dynamic>> filteredMaterials = [];
  List<Map<String, dynamic>> favoriteMaterials = [];
  List<Map<String, dynamic>> savedMaterials = [];
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _sermonsKey = GlobalKey();

  final Set<String> downloadingFiles = {};
  final Set<String> pausedDownloads = {};
  final Map<String, double> downloadProgress = {};
  final ValueNotifier<int> downloadRefresh = ValueNotifier<int>(0);
  final Map<String, String> downloadSizes = {};
  final Map<String, String> downloadedFiles = {};
  final Map<String, CancelToken> downloadTokens = {};

  bool loading = true;
  bool showDownloadedOnly = false;
  int selectedTab = 0;
  String? error;
  String currentTitle = '';
  String? currentUrl;

  Future<void> saveDownloadedFiles() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      'downloaded_files',
      jsonEncode(downloadedFiles),
    );
  }
  Future<void> saveFavoriteMaterials() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      'favorite_materials',
      jsonEncode(favoriteMaterials),
    );
  }

  Future<void> loadFavoriteMaterials() async {
    final prefs = await SharedPreferences.getInstance();

    final saved = prefs.getString('favorite_materials');

    if (saved != null) {
      final List decoded = jsonDecode(saved);

      if (!mounted) return;

      setState(() {
        favoriteMaterials = decoded
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
      });
    }
  }
  Future<void> toggleFavorite(Map<String, dynamic> item) async {
    final id = item['id']?.toString();

    if (id == null) return;

    final index = favoriteMaterials.indexWhere(
          (material) => material['id']?.toString() == id,
    );

    setState(() {
      if (index >= 0) {
        favoriteMaterials.removeAt(index);
      } else {
        favoriteMaterials.add(item);
      }
    });

    await saveFavoriteMaterials();
  }
  Future<void> loadDownloadedFiles() async {
    final prefs = await SharedPreferences.getInstance();
    final savedFiles = prefs.getString('downloaded_files');

    if (savedFiles != null) {
      final Map<String, dynamic> decoded = jsonDecode(savedFiles);

      downloadedFiles.clear();

      decoded.forEach((key, value) {
        downloadedFiles[key] = value.toString();
      });
    }

    final existingFiles = <String, String>{};

    for (final entry in downloadedFiles.entries) {
      if (await File(entry.value).exists()) {
        existingFiles[entry.key] = entry.value;
      }
    }

    downloadedFiles
      ..clear()
      ..addAll(existingFiles);

    await saveDownloadedFiles();

    if (mounted) {
      setState(() {});
    }
  }

  @override

  @override
  void initState() {
    super.initState();
    initializeApp();
    loadFavoriteMaterials();
  }
  Future<void> initializeApp() async {
    await loadDownloadedFiles();
    await fetchMaterials();
  }

  Future<void> fetchMaterials() async {
    try {
      final response = await http.get(
        Uri.parse('https://mohamedalahadi.com/api/materials'),
      );

      if (response.statusCode != 200) {
        throw Exception('فشل الاتصال بالموقع');
      }

      final List data = jsonDecode(response.body);

      materials = data
          .where((item) =>
      item['status'] == 'published' &&
          item['content_type'] == 'audio' &&
          item['audio_url'] != null &&
          item['audio_url'].toString().isNotEmpty)
          .map((item) => Map<String, dynamic>.from(item))
          .toList();

      filteredMaterials = materials;
      final prefs = await SharedPreferences.getInstance();

      await prefs.setString(
        'saved_materials',
        jsonEncode(materials),
      );

      if (mounted) {
        setState(() {
          loading = false;
          error = null;
        });
      }
    } catch (e) {
      final prefs = await SharedPreferences.getInstance();
      final savedData = prefs.getString('saved_materials');

      if (savedData != null) {
        final List decoded = jsonDecode(savedData);

        materials = decoded
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) {
          final id = (item['id'] ?? item['audio_url']).toString();
          final path = downloadedFiles[id];

          return path != null;
        })
            .toList();

        filteredMaterials = materials;

        if (mounted) {
          setState(() {
            loading = false;
            error = null;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            loading = false;
            error = 'لا توجد خطب محفوظة على الجهاز';
          });
        }
      }
    }
  }

  Widget _buildMaterialItem(Map<String, dynamic> item) {
    final id = (item['id'] ?? item['audio_url']).toString();
    final title = item['title']?.toString() ?? 'بدون عنوان';
    final category = item['category_name']?.toString() ?? '';
    final isCurrent = currentUrl == item['audio_url']?.toString();
    final isDownloading = downloadingFiles.contains(id);
    final isDownloaded = downloadedFiles[id] != null;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: widget.isDarkMode ? navyLight : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: gold.withValues(alpha: 0.35),
        ),
      ),

        child: ListTile(
          onTap: () async {
            final url = item['audio_url']?.toString() ?? '';

            if (currentUrl != url) {
              await playMaterial(item);
            } else if (!player.playing) {
              await player.play();
            }

            if (!mounted) return;

            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FullPlayerPage(
                  player: player,
                  title: title,
                  item: item,
                  materials: materials,
                  onToggleFavorite: toggleFavorite,
                  favoriteMaterials: favoriteMaterials,
                  onPlayMaterial: playMaterial,
                ),
              ),
            );
          },
          leading: IconButton(
            icon: Icon(
              isCurrent && player.playing
                  ? Icons.pause_circle
                  : Icons.play_circle,
              color: gold,
              size: 38,
            ),
            onPressed: () async {
              await playMaterial(item);
            },
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: widget.isDarkMode ? Colors.white : navy,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (isDownloading) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: downloadProgress[id] ?? 0,
                  backgroundColor: widget.isDarkMode
                      ? Colors.white24
                      : Colors.black12,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    widget.isDarkMode ? Colors.amber : Colors.deepOrange,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  downloadSizes[id] ?? 'جاري التحميل...',
                  style: TextStyle(
                    color: widget.isDarkMode ? Colors.white70 : Colors.black87,
                    fontSize: 12,
                  ),
                ),

              ],
            ],
          ),
          subtitle: Text(
            category,
            style: TextStyle(
              color: widget.isDarkMode ? ivory : navy,
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isDownloading)
                IconButton(
                  onPressed: () => cancelDownload(id),
                  icon: const Icon(
                    Icons.stop_circle,
                    color: Colors.redAccent,
                    size: 28,
                  ),
                )

                else if (pausedDownloads.contains(id))
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.pause_circle,
                          color: Colors.amber,
                          size: 27,
                        ),
                        IconButton(
                          onPressed: () => downloadMaterial(item),
                          icon: const Icon(
                            Icons.download,
                            color: gold,
                            size: 26,
                          ),
                          tooltip: 'استكمال التحميل',
                        ),
                      ],
                    )
              else if (isDownloaded) ...[
                const Icon(
                  Icons.check_circle,
                  color: Colors.green,
                  size: 25,
                ),
                IconButton(
                  onPressed: () => deleteDownloadedMaterial(item),
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                    size: 25,
                  ),
                ),
              ]
              else
                IconButton(
                  onPressed: () => downloadMaterial(item),
                  icon: const Icon(
                    Icons.download,
                    color: gold,
                    size: 26,
                  ),
                ),
            ],
          ),
        ),
    );
  }

  void searchMaterials(String query) {
    setState(() {
      filteredMaterials = materials.where((item) {
        final title = (item['title'] ?? '').toString();
        final author = (item['author'] ?? '').toString();
        final category = (item['category_name'] ?? '').toString();
        final description = (item['description'] ?? '').toString();

        final text =
        '$title $author $category $description'.toLowerCase();

        return text.contains(query.trim().toLowerCase());
      }).toList();
    });
  }


  Future<void> playMaterial(Map<String, dynamic> item) async {
    final id = (item['id'] ?? item['audio_url']).toString();
    final url = item['audio_url']?.toString() ?? '';
    final title = item['title']?.toString() ?? 'خطبة';
    final artist = item['author']?.toString() ??
        'الشيخ محمد أحمد الهادي الكرار';

    if (url.isEmpty) return;

    try {
      if (currentUrl == url && player.playing) {
        await player.pause();
        if (mounted) setState(() {});
        return;
      }

      if (currentUrl != url) {
        final localPath = downloadedFiles[id];

        if (localPath != null && await File(localPath).exists()) {
          await player.setAudioSource(
            AudioSource.file(
              localPath,
              tag: MediaItem(
                id: id,
                album: 'مكتبة الشيخ محمد أحمد الهادي الكرار',
                title: title,
                artist: artist,
              ),
            ),
          );
        } else {
          await player.setAudioSource(
            AudioSource.uri(
              Uri.parse(url),
              tag: MediaItem(
                id: id,
                album: 'مكتبة الشيخ محمد أحمد الهادي الكرار',
                title: title,
                artist: artist,
              ),
            ),
          );
        }

        currentUrl = url;
        currentTitle = title;
      }

      if (mounted) setState(() {});

      await player.play();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تعذر تشغيل الملف الصوتي'),
          ),
        );
      }
    }
  }






  Future<String> downloadAudio({
    required CancelToken cancelToken,
    required String audioUrl,
    required String title,
    required String id,
  }) async {
    final directory = await getApplicationDocumentsDirectory();

    final safeTitle = title.replaceAll(
      RegExp(r'[\\/:*?"<>|]'),
      '_',
    );

    final safeId = id.replaceAll(
      RegExp(r'[\\/:*?"<>|]'),
      '_',
    );

    final audioUri = Uri.parse(audioUrl);

    final originalName = audioUri.pathSegments.isNotEmpty
        ? audioUri.pathSegments.last
        : '';

    final extension = originalName.contains('.')
        ? '.${originalName.split('.').last}'
        : '.mp3';

    final fileName = '${safeId}_$safeTitle$extension';
    final filePath = '${directory.path}/$fileName';
    final file = File(filePath);

    final downloadedBytes = await file.exists()
        ? await file.length()
        : 0;

    final downloadUri = Uri.parse(
      'https://mohamedalahadi.com/api/download',
    ).replace(queryParameters: {
      'url': audioUrl,
      'filename': fileName,
    });

    final dio = Dio();

    final response = await dio.get<ResponseBody>(
      downloadUri.toString(),
      options: Options(
        responseType: ResponseType.stream,
        headers: downloadedBytes > 0
            ? {'Range': 'bytes=$downloadedBytes-'}
            : {},
        validateStatus: (status) =>
        status == 200 || status == 206,
      ),
      cancelToken: cancelToken,
    );

    final statusCode = response.statusCode ?? 0;
    final contentRange =
    response.headers.value('content-range');

    final append = downloadedBytes > 0 && statusCode == 206;

    if (append &&
        (contentRange == null ||
            !contentRange.startsWith('bytes $downloadedBytes-'))) {
      throw Exception('استجابة الاستكمال غير صحيحة');
    }

    final contentLength = int.tryParse(
      response.headers.value(Headers.contentLengthHeader) ?? '',
    ) ??
        0;

    final totalBytes = append
        ? downloadedBytes + contentLength
        : contentLength;

    final responseBody = response.data;

    if (responseBody == null) {
      throw Exception('لم يصل محتوى الملف');
    }

    final raf = await file.open(
      mode: append ? FileMode.append : FileMode.write,
    );

    int received = 0;

    try {
      await for (final chunk in responseBody.stream) {
        await raf.writeFrom(chunk);
        received += chunk.length;

        final currentBytes =
            (append ? downloadedBytes : 0) + received;

        if (mounted) {
          setState(() {
            downloadProgress[id] = totalBytes > 0
                ? (currentBytes / totalBytes).clamp(0.0, 1.0)
                : 0;

            downloadSizes[id] =
            '${(currentBytes / (1024 * 1024)).toStringAsFixed(1)} / ${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
          });

          downloadRefresh.value++;
        }
      }
    } finally {
      await raf.close();
    }

    return filePath;
  }


  void cancelDownload(String id) {
    final token = downloadTokens[id];

    if (token != null && !token.isCancelled) {
      token.cancel('stopped');

      setState(() {
        pausedDownloads.add(id);
        downloadingFiles.remove(id);
      });

      downloadRefresh.value++;
    }
  }

  Future<void> downloadMaterial(Map<String, dynamic> item) async {
    final id = (item['id'] ?? item['audio_url']).toString();
    final title = item['title']?.toString() ?? 'خطبة';
    final url = item['audio_url']?.toString() ?? '';

    if (url.isEmpty || downloadingFiles.contains(id)) return;

    final cancelToken = CancelToken();
    downloadTokens[id] = cancelToken;

    setState(() {
      pausedDownloads.remove(id);
      downloadingFiles.add(id);
      downloadRefresh.value++;
    });

    try {
      final path = await downloadAudio(
        audioUrl: url,
        title: title,
        id: id,
        cancelToken: cancelToken,
      );

      final downloadedFile = File(path);

      if (!await downloadedFile.exists()) return;

      final fileSize = await downloadedFile.length();

      if (fileSize == 0 || !mounted) return;

      setState(() {
        downloadedFiles[id] = path;
        downloadRefresh.value++;
      });

      await saveDownloadedFiles();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم تحميل: $title')),
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) return;

      debugPrint('DOWNLOAD ERROR: ${e.message}');
      debugPrint('STATUS CODE: ${e.response?.statusCode}');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('خطأ التحميل: ${e.message}'),
          duration: const Duration(seconds: 8),
        ),
      );
    } catch (e) {
      debugPrint('DOWNLOAD ERROR: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('فشل تحميل الملف')),
      );
    } finally {
      downloadTokens.remove(id);

      if (mounted) {
        setState(() {
          downloadingFiles.remove(id);
          downloadRefresh.value++;
          downloadProgress.remove(id);
          downloadSizes.remove(id);
        });
      }
    }
  }



  Future<void> deleteDownloadedMaterial(
      Map<String, dynamic> item) async {
    final id = (item['id'] ?? item['audio_url']).toString();
    final title = item['title']?.toString() ?? 'الخطبة';
    final path = downloadedFiles[id];

    if (path == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف الخطبة'),
        content: Text('هل تريد حذف "$title" من الجهاز؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );

    if (!mounted || confirm != true) return;

    try {
      if (currentUrl == item['audio_url']?.toString()) {
        await player.stop();
        currentUrl = null;
        currentTitle = '';
      }

      final file = File(path);

      if (await file.exists()) {
        await file.delete();
      }

      downloadedFiles.remove(id);
      await saveDownloadedFiles();

      if (!mounted) return;

      setState(() {});
      downloadRefresh.value++;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حذف الخطبة من الجهاز')),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر حذف الخطبة')),
      );
    }
  }



  @override
  void dispose() {
    player.dispose();
    searchController.dispose();
    _scrollController.dispose();
    connectivitySubscription?.cancel();
    downloadRefresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visibleMaterials = showDownloadedOnly
        ? filteredMaterials.where((item) {
      final id =
      (item['id'] ?? item['audio_url']).toString();

      final path = downloadedFiles[id];

      return path != null;
    }).toList()
        : filteredMaterials;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: widget.isDarkMode ? navy : ivory,

        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: widget.isDarkMode ? navyLight : Colors.white,
          foregroundColor: widget.isDarkMode ? Colors.white : navy,
          title: Text(
            selectedTab == 0
                ? 'خُطبة'
                : selectedTab == 1
                ? 'الخطب المحمّلة'
                : selectedTab == 2
          ? 'قوائم التشغيل'
              : 'الإعدادات',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          centerTitle: true,
        ),



        body: Column(
          children: [
            Expanded(
              child: selectedTab == 2
                  ? PlaylistsPage(
                materials: materials,
                favoriteMaterials: favoriteMaterials,
                isDarkMode: widget.isDarkMode,
                onDownload: (item) => downloadMaterial(item),
                onCancelDownload: cancelDownload,
                downloadedFiles: downloadedFiles,
                downloadingFiles: downloadingFiles,
                pausedDownloads: pausedDownloads,
                downloadProgress: downloadProgress,
                downloadRefresh: downloadRefresh,
                downloadSizes: downloadSizes,
                onDelete: (item) => deleteDownloadedMaterial(item),
                onMaterialTap: (item) async {
                  final url = item['audio_url']?.toString() ?? '';

                  if (currentUrl != url) {
                    await playMaterial(item);
                  } else if (!player.playing) {
                    await player.play();
                  }

                  if (!context.mounted) return;

                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FullPlayerPage(
                        player: player,
                        title: item['title']?.toString() ?? 'خطبة',
                        item: item,
                        materials: materials,
                        onToggleFavorite: toggleFavorite,
                        favoriteMaterials: favoriteMaterials,
                        onPlayMaterial: playMaterial,
                      ),
                    ),
                  );
                },
              )
                  : selectedTab == 3
                  ? SettingsPage(
                isDarkMode: widget.isDarkMode,
                fontSize: widget.fontSize,
                onDarkModeChanged: widget.onDarkModeChanged,
                onFontSizeChanged: widget.onFontSizeChanged,
              )
                  : CustomScrollView(
        controller: _scrollController,
            slivers: [
              SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      children: [
                        if (selectedTab == 0) ...[
                          const SizedBox(height: 25),

                          const Icon(
                            Icons.menu_book,
                            color: gold,
                            size: 65,
                          ),

                          const SizedBox(height: 15),



                     Text(
                      'مكتبة الشيخ محمد أحمد الهادي الكرار',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: gold,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 12),

                    const Text(
                      'ابحث واستمع إلى الخطب والمحاضرات',
                      style: TextStyle(
                        color: ivory,
                        fontSize: 16,
                      ),
                    ),

                    const SizedBox(height: 30),

                    TextField(
                      controller: searchController,
                      onChanged: searchMaterials,
                      textAlign: TextAlign.right,
                      style: const TextStyle(color: navy),
                      decoration: InputDecoration(
                        hintText: 'ابحث عن خطبة أو محاضرة...',
                        prefixIcon: const Icon(Icons.search),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(15),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),

                    const SizedBox(height: 25),

                    Row(
                      key: _sermonsKey,
                      children: [
                        const Text(
                          'الخطب والمحاضرات',
                          style: TextStyle(
                            color: gold,
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 25),
                        Text(
                          '${filteredMaterials.length} مادة',
                          style: const TextStyle(color: ivory),
                        ),
                      ],
                    ),

                    const SizedBox(height: 15),

                        ],
                      ],
                    ),
                  ),
              ),

              if (loading)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(35),
                    child: Center(
                      child: CircularProgressIndicator(color: gold),
                    ),
                  ),
                )
              else if (error != null)
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      Text(
                        error!,
                        style: const TextStyle(color: Colors.white),
                      ),
                      ElevatedButton(
                        onPressed: () {
                          setState(() {
                            loading = true;
                            error = null;
                          });
                          fetchMaterials();
                        },
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                )
              else if (filteredMaterials.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(30),
                      child: Text(
                        'لا توجد نتائج',
                        style: TextStyle(color: ivory),
                      ),
                    ),
                  )
                else if (visibleMaterials.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(25),
                        child: Center(
                          child: Text(
                            showDownloadedOnly
                                ? 'لا توجد خطب محمّلة'
                                : 'لا توجد نتائج',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                            (context, index) {
                          return _buildMaterialItem(visibleMaterials[index]);
                        },
                        childCount: visibleMaterials.length,
                      ),
                    ),
            ],
        ),
            ),

            if (currentUrl != null)
                InkWell(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FullPlayerPage(
                          player: player,
                          title: currentTitle,
                          item: materials.firstWhere(
                                (item) => item['audio_url']?.toString() == currentUrl,
                            orElse: () => materials.first,
                          ),
                          materials: materials,
                          onToggleFavorite: toggleFavorite,
                          favoriteMaterials: favoriteMaterials,
                          onPlayMaterial: playMaterial,
                        ),
                      ),
                    );
                  },
                  child: Container(
                    color: navyLight,
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        const Icon(Icons.headphones, color: gold),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            currentTitle,
                            style: const TextStyle(color: Colors.white),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(Icons.open_in_full, color: gold),
                      ],
                    ),
                  ),
                ),
          ],
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: selectedTab,
          type: BottomNavigationBarType.fixed,
          backgroundColor: widget.isDarkMode ? navyLight : Colors.white,
          selectedItemColor: gold,
          unselectedItemColor:
          widget.isDarkMode ? Colors.white70 : navy,
          onTap: (index) {
            setState(() {
              selectedTab = index;

              if (index == 0) {
                showDownloadedOnly = false;
              } else if (index == 1) {
                showDownloadedOnly = true;
              }
            });
          },
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.home),
              label: 'الرئيسية',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.download),
              label: 'المحملة',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.playlist_play),
              label: 'قوائم التشغيل',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.settings),
              label: 'الإعدادات',
            ),
          ],
        ),
      ),
    );
  }
}
class FullPlayerPage extends StatefulWidget {
  final AudioPlayer player;
  final String title;
  final Map<String, dynamic> item;
  final List<Map<String, dynamic>> materials;
  final Future<void> Function(Map<String, dynamic>) onToggleFavorite;
  final List<Map<String, dynamic>> favoriteMaterials;
  final Future<void> Function(Map<String, dynamic>) onPlayMaterial;
  const FullPlayerPage({
    super.key,
    required this.player,
    required this.title,
    required this.item,
    required this.materials,
    required this.onToggleFavorite,
    required this.favoriteMaterials,
    required this.onPlayMaterial,
  });

  @override
  State<FullPlayerPage> createState() => _FullPlayerPageState();
}

class _FullPlayerPageState extends State<FullPlayerPage> {
  AudioPlayer get player => widget.player;
  late final StreamSubscription<ProcessingState> processingSubscription;
  Future<void> playPrevious() async {
    if (currentMaterials.isEmpty) return;

    final currentIndex = currentMaterials.indexWhere((material) {
      return material['id']?.toString() ==
          currentItem['id']?.toString();
    });

    final previousIndex = currentIndex <= 0
        ? currentMaterials.length - 1
        : currentIndex - 1;

    final previousItem = currentMaterials[previousIndex];

    setState(() {
      currentItem = previousItem;
    });

    await widget.onPlayMaterial(previousItem);
  }
  Future<void> playNext() async {
    if (currentMaterials.isEmpty) return;

    final currentIndex = currentMaterials.indexWhere((material) {
      return material['id']?.toString() == currentItem['id']?.toString();
    });

    int nextIndex;

    if (playMode == 3) {
      // تشغيل عشوائي
      final otherMaterials = currentMaterials
          .where((material) =>
      material['id']?.toString() != currentItem['id']?.toString())
          .toList();

      if (otherMaterials.isEmpty) return;

      otherMaterials.shuffle();
      final nextItem = otherMaterials.first;

      setState(() {
        currentItem = nextItem;
      });

      await widget.onPlayMaterial(nextItem);
      return;
    }

    if (currentIndex == -1) return;

    if (currentIndex == currentMaterials.length - 1) {
      // التكرار الكلي يرجع لأول خطبة
      if (playMode == 2) {
        nextIndex = 0;
      } else {
        return;
      }
    } else {
      nextIndex = currentIndex + 1;
    }

    final nextItem = currentMaterials[nextIndex];

    setState(() {
      currentItem = nextItem;
    });

    await widget.onPlayMaterial(nextItem);
  }

  late Map<String, dynamic> currentItem;
  late List<Map<String, dynamic>> currentMaterials;

  int playMode = 0;
// 0 عادي، 1 تكرار واحدة، 2 تكرار الكل، 3 عشوائي
  bool get isFavorite => widget.favoriteMaterials.any(
        (material) =>
    material['id']?.toString() == currentItem['id']?.toString(),
  );
  double volume = 1.0;
  bool isTimerActive = false;
  String get title => currentItem['title']?.toString() ?? widget.title;

  static const Color navy = Color(0xFF10213A);  static const Color navyLight = Color(0xFF172B45);
  static const Color gold = Color(0xFFC6A15B);
  static const Color ivory = Color(0xFFF7F3EC);

  String formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);

    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }

    return '${duration.inMinutes}:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();

    currentItem = widget.item;

    final category =
    (widget.item['category_name'] ?? '').toString().trim();

    currentMaterials = widget.materials.where((material) {
      return (material['category_name'] ?? '').toString().trim() == category;
    }).toList();

    if (currentMaterials.isEmpty) {
      currentMaterials = [widget.item];
    }

    processingSubscription = player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed &&
          (playMode == 2 || playMode == 3)) {
        playNext();
      }
    });
  }
  @override
  void dispose() {
    processingSubscription.cancel();
    super.dispose();
  }
  @override

  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: navy,
        appBar: AppBar(
          backgroundColor: navy,
          foregroundColor: Colors.white,
          title: const Text('مشغل الصوت'),
          centerTitle: true,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const SizedBox(height: 30),

                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: gold,
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                const SizedBox(height: 30),

                StreamBuilder<Duration?>(
                  stream: player.durationStream,
                  builder: (context, durationSnapshot) {
                    final duration =
                        durationSnapshot.data ?? Duration.zero;

                    return StreamBuilder<Duration>(
                      stream: player.positionStream,
                      builder: (context, positionSnapshot) {
                        final position =
                            positionSnapshot.data ?? Duration.zero;

                        final maxValue =
                        duration.inMilliseconds.toDouble();

                        final currentValue = position.inMilliseconds
                            .toDouble()
                            .clamp(0.0, maxValue > 0 ? maxValue : 1.0);

                        return Column(
                          children: [
                            Slider(
                              value: currentValue,
                              max: maxValue > 0 ? maxValue : 1,
                              activeColor: gold,
                              inactiveColor: ivory.withValues(alpha: 0.3),
                              onChanged: duration > Duration.zero
                                  ? (value) {
                                player.seek(
                                  Duration(
                                    milliseconds: value.toInt(),
                                  ),
                                );
                              }
                                  : null,
                            ),
                            Row(
                              mainAxisAlignment:
                              MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  formatDuration(position),
                                  style: const TextStyle(color: ivory),
                                ),
                                Text(
                                  formatDuration(duration),
                                  style: const TextStyle(color: ivory),
                                ),
                              ],
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),

                const SizedBox(height: 25),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: () {
                        player.seek(
                          player.position - const Duration(seconds: 15),
                        );
                      },
                      icon: const Icon(
                        Icons.replay_10,
                        color: ivory,
                        size: 40,
                      ),
                    ),
                    const SizedBox(width: 25),
                    StreamBuilder<PlayerState>(
                      stream: player.playerStateStream,
                      builder: (context, snapshot) {
                        final playing = snapshot.data?.playing ?? false;

                        return IconButton(
                          onPressed: () {
                            if (playing) {
                              player.pause();
                            } else {
                              player.play();
                            }
                          },
                          icon: Icon(
                            playing
                                ? Icons.pause_circle_filled
                                : Icons.play_circle_fill,
                            color: gold,
                            size: 75,
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 25),
                    IconButton(
                      onPressed: () {
                        final duration =
                            player.duration ?? Duration.zero;
                        final next = player.position +
                            const Duration(seconds: 15);

                        player.seek(next > duration ? duration : next);
                      },
                      icon: const Icon(
                        Icons.forward_10,
                        color: ivory,
                        size: 40,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),

                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'الخطبة السابقة',
                      onPressed: playPrevious,
                      icon: const Icon(
                        Icons.skip_previous,
                        color: ivory,
                        size: 35,
                      ),
                    ),
                    const SizedBox(width: 15),
                    IconButton(
                      tooltip: playMode == 0
                          ? 'التشغيل العادي'
                          : playMode == 1
                          ? 'تكرار الخطبة الواحدة'
                          : playMode == 2
                          ? 'تكرار كل الخطب'
                          : 'التشغيل العشوائي',
                      onPressed: () async {
                        setState(() {
                          playMode = (playMode + 1) % 4;
                        });

                        await player.setLoopMode(
                          playMode == 1 ? LoopMode.one : LoopMode.off,
                        );

                        await player.setShuffleModeEnabled(playMode == 3);
                      },
                      icon: Icon(
                        playMode == 3
                            ? Icons.shuffle
                            : playMode == 2
                            ? Icons.repeat
                            : Icons.repeat_one,
                        color: playMode == 0 ? ivory : gold,
                        size: 30,
                      ),
                    ),
                    const SizedBox(width: 15),
                    IconButton(
                      tooltip:
                      isFavorite ? 'إزالة من المفضلة' : 'إضافة للمفضلة',
                      onPressed: () async {
                        await widget.onToggleFavorite(currentItem);
                        if (mounted) {
                          setState(() {});
                        }
                      },
                      icon: Icon(
                        isFavorite ? Icons.favorite : Icons.favorite_border,
                        color: isFavorite ? Colors.redAccent : ivory,
                        size: 30,
                      ),
                    ),
                    const SizedBox(width: 15),
                    IconButton(
                      tooltip: 'الخطبة التالية',
                      onPressed: playNext,
                      icon: const Icon(
                        Icons.skip_next,
                        color: ivory,
                        size: 35,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 25),
              ],
            ),
          ),
        ),
      ),
    );
  }

}




class AboutSheikhPage extends StatelessWidget {

  final bool isDarkMode;

  const AboutSheikhPage({
    super.key,
    required this.isDarkMode,
  });

  static const Color navy = Color(0xFF10213A);
  static const Color navyLight = Color(0xFF172B45);
  static const Color gold = Color(0xFFC6A15B);
  static const Color ivory = Color(0xFFF7F3EC);

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: isDarkMode ? navy : ivory,
        appBar: AppBar(
          backgroundColor: isDarkMode ? navyLight : Colors.white,
          foregroundColor: isDarkMode ? Colors.white : navy,
          title: const Text('حول الشيخ'),
          centerTitle: true,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 20),

              Container(
                width: 145,
                height: 145,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: gold, width: 3),
                  color: isDarkMode ? navyLight : Colors.white,
                ),
                child: ClipOval(
                  child: SvgPicture.asset(
                    'assets/images/sheikh.svg',
                    fit: BoxFit.cover,
                  ),
                    ),
              ),

              const SizedBox(height: 20),

              const Text(
                'الشيخ محمد أحمد الهادي الكرار',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: gold,
                  fontSize: 23,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 12),

              Text(
                'السيرة الذاتية',
                style: TextStyle(
                  color: isDarkMode ? ivory : navy,
                  fontSize: 18,
                ),
              ),

              const SizedBox(height: 30),

              infoCard(
                'البيانات الشخصية',
                [
                  'الاسم: الشيخ محمد أحمد الهادي الكرار',
                  'تاريخ الميلاد: 27 فبراير 1983م',
                  'مكان الميلاد: قرية الجعليين - ريفي شمال بحري',
                ],
                Icons.person_outline,
              ),

              infoCard(
                'المؤهلات والمسيرة العلمية',
                [
                  'بكالوريوس الشريعة الإسلامية، الجامعة الإسلامية بالمدينة المنورة، المملكة العربية السعودية (2003 - 2007م).',
                  'تمهيدي الماجستير في الشريعة الإسلامية، جامعة إفريقيا العالمية (2010 - 2011م).',
                  'شهادة حفظ القرآن الكريم كاملاً.',
                  'المرحلة الثانوية (تحفيظ القرآن الكريم)، محافظة عفيف (1999 - 2001م).',
                  'المرحلة المتوسطة (تحفيظ القرآن الكريم)، محافظة عفيف (1995 - 1998م).',
                  'المرحلة الابتدائية (تحفيظ القرآن الكريم)، محافظة عفيف (1990 - 1995م).',
                ],
                Icons.school_outlined,
              ),

              infoCard(
                'الخبرات والنشاط التدريسي',
                [
                  'تدريس التفسير وأصول التفسير وأصول الفقه بمركز ابن عثيمين للدراسات الشرعية بالكدرو لمدة 7 سنوات.',
                  'تدريس التفسير وأصول التفسير وأصول الفقه بمعهد الإمام البخاري للحديث وعلومه بالصحافة لمدة 4 سنوات.',
                ],
                Icons.menu_book,
              ),

              const SizedBox(height: 20),

              Text(
                'مكتبة الشيخ محمد أحمد الهادي الكرار',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: gold,
                  fontSize: 15,
                ),
              ),

              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget infoCard(
      String title,
      List<String> items,
      IconData icon,
      ) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDarkMode ? navyLight : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: gold.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: gold, size: 25),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: gold,
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 25),

          ...items.map(
                (item) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '• ',
                    style: TextStyle(
                      color: gold,
                      fontSize: 18,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      item,
                      style: TextStyle(
                        color: isDarkMode ? ivory : navy,
                        fontSize: 15,
                        height: 1.8,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}


class StatItem extends StatelessWidget {
  final String number;
  final String label;

  const StatItem({
    super.key,
    required this.number,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 135,
      child: Column(
        children: [
          Text(
            number,
            style: const TextStyle(
              color: Color(0xFFC6A15B),
              fontSize: 32,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFF7F3EC),
              fontSize: 16,
            ),
          ),
        ],
      ),
    );
  }
}
class SettingsPage extends StatefulWidget {
  final bool isDarkMode;
  final double fontSize;
  final ValueChanged<bool> onDarkModeChanged;
  final ValueChanged<double> onFontSizeChanged;

  const SettingsPage({
    super.key,
    required this.isDarkMode,
    required this.fontSize,
    required this.onDarkModeChanged,
    required this.onFontSizeChanged,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const Color navy = Color(0xFF10213A);
  static const Color navyLight = Color(0xFF172B45);
  static const Color gold = Color(0xFFC6A15B);
  static const Color ivory = Color(0xFFF7F3EC);

  late bool isDarkMode;
  late double fontSize;

  @override
  void initState() {
    super.initState();
    isDarkMode = widget.isDarkMode;
    fontSize = widget.fontSize;
  }
  Future<void> contactUs() async {
    final Uri emailUri = Uri.parse(
      'mailto:beekoob7@gmail.com?subject=${Uri.encodeComponent('التواصل مع تطبيق خُطبة')}',
    );

    await launchUrl(
      emailUri,
      mode: LaunchMode.externalApplication,
    );
  }
  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: isDarkMode ? navy : ivory,
        appBar: AppBar(
          title: const Text('الإعدادات'),
          backgroundColor: isDarkMode ? navyLight : Colors.white,
          foregroundColor: isDarkMode ? gold : navy,
        ),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            SwitchListTile(
              secondary: Icon(
                Icons.dark_mode,
                color: isDarkMode ? gold : navy,
              ),
              title: Text(
                'الوضع الليلي',
                style: TextStyle(
                  color: isDarkMode ? Colors.white : navy,
                ),
              ),
              value: isDarkMode,
              onChanged: (value) {
                setState(() {
                  isDarkMode = value;
                });
                widget.onDarkModeChanged(value);
              },
            ),
            const SizedBox(height: 15),
            ListTile(
              leading: Icon(
                Icons.text_fields,
                color: isDarkMode ? gold : navy,
              ),
              title: Text(
                'حجم الخط',
                style: TextStyle(
                  color: isDarkMode ? Colors.white : navy,
                ),
              ),
              subtitle: Text(
                'حجم الخط الحالي: ${fontSize.toInt()}',
                style: TextStyle(
                  color: isDarkMode ? ivory : navy,
                ),
              ),
            ),
            Slider(
              value: fontSize,
              min: 12,
              max: 24,
              divisions: 6,
              label: fontSize.toInt().toString(),
              activeColor: gold,
              onChanged: (value) {
                setState(() {
                  fontSize = value;
                });
                widget.onFontSizeChanged(value);
              },
            ),

            ListTile(
              leading: Icon(
                Icons.person,
                color: isDarkMode ? gold : navy,
              ),
              title: Text(
                'عن الشيخ',
                style: TextStyle(
                  color: isDarkMode ? Colors.white : navy,
                ),
              ),
              subtitle: Text(
                'نبذة عن الشيخ محمد أحمد الهادي الكرار',
                style: TextStyle(
                  color: isDarkMode ? ivory : navy,
                ),
              ),
              trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AboutSheikhPage(
                      isDarkMode: isDarkMode,
                    ),
                  ),
                );
              },
            ),

            const Divider(color: Colors.white24),
            ListTile(
              leading: Icon(
                Icons.info_outline,
                color: isDarkMode ? gold : navy,
              ),
              title: Text(
                'حول التطبيق',
                style: TextStyle(
                  color: isDarkMode ? Colors.white : navy,
                ),
              ),
              subtitle: Text(
                'معلومات عن تطبيق خُطبة',
                style: TextStyle(
                  color: isDarkMode ? ivory : navy,
                ),
              ),
              trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                onTap: () {
                  showDialog(
                    context: context,
                    builder: (context) => AlertDialog(
                      backgroundColor: isDarkMode ? navyLight : Colors.white,
                      title: Text(
                        'حول التطبيق',
                        style: TextStyle(color: isDarkMode ? gold : navy),
                      ),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'خُطبة\nالإصدار 1.5.0\n'
                                'تطوير وبرمجة: Abubaker Hafize Ibrahime\n'
                                'تطبيق للاستماع إلى الخطب الصوتية.',
                            style: TextStyle(
                              color: isDarkMode ? Colors.white : navy,
                            ),
                          ),

                          const SizedBox(height: 16),

                          const Text('تواصل معنا:'),

                          TextButton(
                            onPressed: contactUs,
                            child: const Text('beekoob7@gmail.com'),
                          ),

                          const SizedBox(height: 8),

                          TextButton(
                            onPressed: () {
                              launchUrl(
                                Uri.parse('https://www.mohamedalahadi.com/'),
                                mode: LaunchMode.externalApplication,
                              );
                            },
                            child: const Text('زيارة الموقع الرسمي'),
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('إغلاق'),
                        ),
                      ],
                    ),
                  );
                },

            ),
          ],
        ),
      ),
    );
  }
}

class PlaylistsPage extends StatelessWidget {
  static const Color navy = Color(0xFF10213A);
  static const Color navyLight = Color(0xFF172B45);
  static const Color gold = Color(0xFFC6A15B);
  static const Color ivory = Color(0xFFF7F3EC);
  final List<Map<String, dynamic>> materials;
  final List<Map<String, dynamic>> favoriteMaterials;
  final bool isDarkMode;
  final Future<void> Function(Map<String, dynamic>) onDownload;
  final void Function(String) onCancelDownload;
  final Map<String, String> downloadedFiles;
  final Set<String> downloadingFiles;
  final Set<String> pausedDownloads;
  final Map<String, double> downloadProgress;
  final ValueNotifier<int> downloadRefresh;
  final Map<String, String> downloadSizes;
  final Future<void> Function(Map<String, dynamic>) onDelete;
  final Future<void> Function(Map<String, dynamic>) onMaterialTap;

  const PlaylistsPage({
    super.key,
    required this.materials,
    required this.favoriteMaterials,
    required this.isDarkMode,
    required this.onMaterialTap,
    required this.onDownload,
    required this.onCancelDownload,
    required this.downloadedFiles,
    required this.downloadingFiles,
    required this.pausedDownloads,
    required this.downloadProgress,
    required this.downloadRefresh,
    required this.downloadSizes,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final Map<String, List<Map<String, dynamic>>> categories = {};

    for (final item in materials) {
      final category =
      (item['category_name'] ?? '').toString().trim();

      final name = category.isEmpty ? 'غير مصنف' : category;

      categories.putIfAbsent(name, () => []).add(item);
    }
    if (favoriteMaterials.isNotEmpty) {
      categories['المفضلة'] = favoriteMaterials;
    }
    final entries = categories.entries.toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        color: isDarkMode ? navy : ivory,
        child: entries.isEmpty
            ? Center(
          child: Text(
            'لا توجد قوائم تشغيل حالياً',
            style: TextStyle(
              color: isDarkMode ? ivory : navy,
              fontSize: 16,
            ),
          ),
        )
            : ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];

            return Card(
              color: isDarkMode ? navyLight : Colors.white,
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const Icon(
                  Icons.playlist_play,
                  color: gold,
                  size: 35,
                ),
                title: Text(
                  entry.key,
                  style: TextStyle(
                    color: isDarkMode ? ivory : navy,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                subtitle: Text(
                  '${entry.value.length} مادة',
                  style: TextStyle(
                    color: isDarkMode
                        ? Colors.white70
                        : Colors.black54,
                  ),
                ),
                trailing: Icon(
                  Icons.arrow_forward_ios,
                  color: gold,
                  size: 17,
                ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CategoryMaterialsPage(
                          category: entry.key,
                          materials: entry.value,
                          isDarkMode: isDarkMode,
                          onMaterialTap: onMaterialTap,
                          onDownload: onDownload,
                          onCancelDownload: onCancelDownload,
                          downloadedFiles: downloadedFiles,
                          downloadingFiles: downloadingFiles,
                          pausedDownloads: pausedDownloads,
                          downloadProgress: downloadProgress,
                          downloadRefresh: downloadRefresh,
                          downloadSizes: downloadSizes,
                          onDelete: onDelete,
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      );
    }
  }

class CategoryMaterialsPage extends StatelessWidget {
  static const Color navy = Color(0xFF10213A);
  static const Color navyLight = Color(0xFF172B45);
  static const Color gold = Color(0xFFC6A15B);
  static const Color ivory = Color(0xFFF7F3EC);
  final String category;
  final List<Map<String, dynamic>> materials;
  final bool isDarkMode;
  final Future<void> Function(Map<String, dynamic>) onMaterialTap;
  final Future<void> Function(Map<String, dynamic>) onDownload;
  final void Function(String) onCancelDownload;
  final Map<String, String> downloadedFiles;
  final Set<String> downloadingFiles;
  final Set<String> pausedDownloads;
  final Map<String, double> downloadProgress;
  final ValueNotifier<int> downloadRefresh;
  final Map<String, String> downloadSizes;
  final Future<void> Function(Map<String, dynamic>) onDelete;
  const CategoryMaterialsPage({
    super.key,
    required this.category,
    required this.materials,
    required this.isDarkMode,
    required this.onMaterialTap,
    required this.onDownload,
    required this.onCancelDownload,
    required this.downloadedFiles,
    required this.downloadingFiles,
    required this.pausedDownloads,
    required this.downloadProgress,
    required this.downloadRefresh,
    required this.downloadSizes,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: isDarkMode ? navy : ivory,
        appBar: AppBar(
          backgroundColor: isDarkMode ? navyLight : Colors.white,
          foregroundColor: isDarkMode ? ivory : navy,
          title: Text(category),
        ),
body: ValueListenableBuilder<int>(
valueListenable: downloadRefresh,
builder: (context, refreshValue, child) {
return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: materials.length,
          itemBuilder: (context, index) {
            final item = materials[index];

            final title =
            (item['title'] ?? 'بدون عنوان').toString();
            final id = (item['id'] ?? item['audio_url']).toString();

            return Card(
              color: isDarkMode ? navyLight : Colors.white,
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(
                  Icons.play_circle_fill,
                  color: gold,
                  size: 35,
                ),
                title: Text(
                  title,
                  style: TextStyle(
                    color: isDarkMode ? ivory : navy,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  (item['author'] ?? '').toString(),
                  style: TextStyle(
                    color: isDarkMode
                        ? Colors.white70
                        : Colors.black54,
                  ),
                ),
                trailing: downloadingFiles.contains(id)
                    ? SizedBox(
                  width: 165,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            LinearProgressIndicator(
                              value: downloadProgress[id] ?? 0,
                              backgroundColor:
                              isDarkMode ? Colors.white24 : Colors.black12,
                              valueColor:
                              const AlwaysStoppedAnimation<Color>(gold),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              downloadSizes[id] ?? 'جاري التحميل...',
                              style: TextStyle(
                                color: isDarkMode ? ivory : navy,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => onCancelDownload(id),
                        icon: const Icon(
                          Icons.stop_circle,
                          color: Colors.redAccent,
                          size: 27,
                        ),
                      ),
                    ],
                  ),
                )
                    : pausedDownloads.contains(id)
                    ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.pause_circle,
                      color: Colors.amber,
                      size: 27,
                    ),
                    IconButton(
                      onPressed: () => onDownload(item),
                      icon: const Icon(
                        Icons.download,
                        color: gold,
                        size: 26,
                      ),
                      tooltip: 'استكمال التحميل',
                    ),
                  ],
                )
                    : downloadedFiles.containsKey(id)
                    ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.check_circle,
                      color: Colors.green,
                      size: 25,
                    ),
                    IconButton(
                      onPressed: () => onDelete(item),
                      icon: const Icon(
                        Icons.delete_outline,
                        color: Colors.redAccent,
                        size: 25,
                      ),
                    ),
                  ],
                )
                    : IconButton(
                  icon: const Icon(
                    Icons.download,
                    color: gold,
                    size: 28,
                  ),
                  onPressed: () async {
                    await onDownload(item);
                  },
                ),

                onTap: () async {
                  await onMaterialTap(item);
                },
              ),
            );
          },
);
},
),
      ),
    );
  }
}
