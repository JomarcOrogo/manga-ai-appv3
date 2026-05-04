import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://ygbocpjpozcshtkrppxv.supabase.co',
    anonKey: 'sb_publishable_JjpRkqSlBahrhuClbZ1-gg_HzYdRnVx',
  );

  runApp(const MangaAiApp());
}

class MangaAiApp extends StatelessWidget {
  const MangaAiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'AI Manga Discovery Chatbot',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F0F14),
        cardColor: const Color(0xFF1B1B24),
        colorScheme: const ColorScheme.dark(
          primary: Colors.deepPurpleAccent,
          secondary: Colors.purpleAccent,
        ),
      ),
      home: Supabase.instance.client.auth.currentUser == null
          ? const AuthPage()
          : const ChatPage(),
    );
  }
}

class ChatMessage {
  final String text;
  final bool isUser;
  final List<dynamic> results;

  ChatMessage({
    required this.text,
    required this.isUser,
    this.results = const [],
  });
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  final nameController = TextEditingController();

  bool isLoading = false;
  bool isLoginMode = true;
  String message = '';

  Future<void> handleAuth() async {
    final email = emailController.text.trim();
    final password = passwordController.text.trim();

    if (email.isEmpty || password.isEmpty) {
      setState(() => message = 'Email and password are required.');
      return;
    }

    setState(() {
      isLoading = true;
      message = '';
    });

    try {
      if (isLoginMode) {
        await Supabase.instance.client.auth.signInWithPassword(
          email: email,
          password: password,
        );
      } else {
        await Supabase.instance.client.auth.signUp(
          email: email,
          password: password,
          data: {'full_name': nameController.text.trim()},
        );
      }

      if (!mounted) return;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const ChatPage()),
      );
    } catch (e) {
      setState(() {
        message = e.toString();
      });
    } finally {
      setState(() {
        isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F0F14),
      body: Center(
        child: Container(
          width: 420,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF1B1B24),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isLoginMode ? 'Login' : 'Register',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (!isLoginMode) ...[
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Full Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
              ],

              TextField(
                controller: emailController,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),

              TextField(
                controller: passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: isLoading ? null : handleAuth,
                  child: Text(
                    isLoading
                        ? 'Please wait...'
                        : isLoginMode
                        ? 'Login'
                        : 'Register',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () {
                  setState(() {
                    isLoginMode = !isLoginMode;
                    message = '';
                  });
                },
                child: Text(
                  isLoginMode
                      ? 'No account? Register'
                      : 'Already have an account? Login',
                ),
              ),
              if (message.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  message,
                  style: const TextStyle(color: Colors.redAccent),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController promptController = TextEditingController();
  final List<ChatMessage> messages = [];
  final ScrollController scrollController = ScrollController();

  bool isLoading = false;
  final String apiUrl = 'http://127.0.0.1:8000/chat';
  final String historyUrl = 'http://127.0.0.1:8000/history';

  Future<void> sendMessage() async {
    final prompt = promptController.text.trim();
    if (prompt.isEmpty) return;
    final userId = Supabase.instance.client.auth.currentUser?.id;

    setState(() {
      messages.add(ChatMessage(text: prompt, isUser: true));
      isLoading = true;
    });

    promptController.clear();
    scrollToBottom();

    try {
      final response = await http.post(
        Uri.parse(apiUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'prompt': prompt, 'user_id': userId}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        final assistantMessage =
            data['assistant_message'] ?? 'Here are some recommendations.';
        final results = data['results'] ?? [];

        setState(() {
          messages.add(
            ChatMessage(
              text: assistantMessage,
              isUser: false,
              results: results,
            ),
          );
        });
      } else {
        setState(() {
          messages.add(
            ChatMessage(
              text: 'Server error: ${response.statusCode}\n${response.body}',
              isUser: false,
            ),
          );
        });
      }
    } catch (e) {
      setState(() {
        messages.add(
          ChatMessage(text: 'Failed to connect to backend.\n$e', isUser: false),
        );
      });
    } finally {
      setState(() {
        isLoading = false;
      });
      scrollToBottom();
    }
  }

  Future<void> showSearchHistory() async {
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;

      if (userId == null) {
        throw Exception('No logged-in user found.');
      }

      final response = await http.get(Uri.parse('$historyUrl?user_id=$userId'));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final history = data['history'] ?? [];

        if (!mounted) return;

        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Search History'),
            content: SizedBox(
              width: 500,
              height: 400,
              child: history.isEmpty
                  ? const Center(child: Text('No search history yet.'))
                  : ListView.builder(
                      itemCount: history.length,
                      itemBuilder: (context, index) {
                        final item = history[index];

                        return ListTile(
                          title: Text(item['prompt'] ?? 'No prompt'),
                          subtitle: Text(item['created_at'] ?? ''),
                          onTap: () {
                            Navigator.pop(context);
                            promptController.text = item['prompt'] ?? '';
                          },
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      } else {
        throw Exception('Failed to load history: ${response.statusCode}');
      }
    } catch (e) {
      if (!mounted) return;

      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('History Error'),
          content: Text('Failed to load history.\n$e'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }

  void scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 150), () {
      if (scrollController.hasClients) {
        scrollController.animateTo(
          scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> openUrl(String? url) async {
    if (url == null || url.isEmpty) return;

    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.platformDefault);
    }
  }

  void showReadHerePlaceholder() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Read Here'),
        content: const Text(
          'Reading source integration is planned for the next phase.\n\nFor now, you can use View Details to open the title information page.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Widget buildBubble(ChatMessage message) {
    final alignment = message.isUser
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start;
    final bubbleColor = message.isUser
        ? Colors.deepPurpleAccent.withOpacity(0.85)
        : const Color(0xFF1E1E2A);

    return Column(
      crossAxisAlignment: alignment,
      children: [
        Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(14),
          constraints: const BoxConstraints(maxWidth: 700),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            message.text,
            style: const TextStyle(fontSize: 15, height: 1.4),
          ),
        ),
        if (message.results.isNotEmpty)
          ...message.results.map((item) => buildRecommendationCard(item)),
      ],
    );
  }

  Widget buildGenreChips(List<dynamic> genres) {
    if (genres.isEmpty) {
      return const Text('Genres: N/A', style: TextStyle(color: Colors.white70));
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: genres.map((genre) {
        return Chip(
          label: Text(
            genre.toString(),
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: Colors.deepPurple.withOpacity(0.25),
          side: BorderSide.none,
        );
      }).toList(),
    );
  }

  Widget buildRecommendationCard(dynamic item) {
    final imageUrl = item['image_url'];
    final title = item['title'] ?? 'No title';
    final type = item['type'] ?? 'Unknown';
    final score = item['score']?.toString() ?? 'N/A';
    final rank = item['rank']?.toString() ?? 'N/A';
    final popularity = item['popularity']?.toString() ?? 'N/A';
    final members = item['members']?.toString() ?? 'N/A';
    final status = item['status'] ?? 'Unknown';
    final chapters = item['chapters']?.toString() ?? 'Unknown';
    final genres = item['genres'] ?? [];
    final why = item['why_it_matches'] ?? 'No explanation available.';
    final detailsUrl = item['jikan_url'];
    final trend = item['trend_history'];

    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 10),
      child: Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (imageUrl != null && imageUrl.toString().isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    imageUrl,
                    width: 95,
                    height: 135,
                    fit: BoxFit.cover,
                    webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                    errorBuilder: (context, error, stackTrace) {
                      return Container(
                        width: 95,
                        height: 135,
                        color: Colors.grey.shade800,
                        alignment: Alignment.center,
                        child: const Icon(Icons.broken_image),
                      );
                    },
                  ),
                )
              else
                Container(
                  width: 95,
                  height: 135,
                  color: Colors.grey.shade800,
                  alignment: Alignment.center,
                  child: const Icon(Icons.image_not_supported),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('Type: $type'),
                    const SizedBox(height: 4),
                    Text('Score: $score'),
                    const SizedBox(height: 4),
                    Text('Current Rank: #$rank'),
                    const SizedBox(height: 4),
                    Text('Current Popularity: #$popularity'),
                    const SizedBox(height: 4),
                    Text('Members: $members'),
                    Text('Status: $status'),
                    const SizedBox(height: 4),
                    Text('Chapters: $chapters'),
                    const SizedBox(height: 10),
                    buildGenreChips(genres),
                    if (trend != null && trend['available'] == true) ...[
                      const SizedBox(height: 10),
                      const Text(
                        'Historical Trend',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Last Week Rank: #${trend['last_week']?['rank'] ?? 'N/A'}',
                      ),
                      Text(
                        'Last Month Rank: #${trend['last_month']?['rank'] ?? 'N/A'}',
                      ),
                      Text(
                        'Last Week Popularity: #${trend['last_week']?['popularity'] ?? 'N/A'}',
                      ),
                      Text(
                        'Last Month Popularity: #${trend['last_month']?['popularity'] ?? 'N/A'}',
                      ),
                    ] else ...[
                      const SizedBox(height: 10),
                      const Text(
                        'Historical trend: Not available yet',
                        style: TextStyle(color: Colors.white60),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(why, style: const TextStyle(height: 1.45)),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        ElevatedButton.icon(
                          onPressed: () => openUrl(detailsUrl),
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('View Details'),
                        ),
                        OutlinedButton.icon(
                          onPressed: showReadHerePlaceholder,
                          icon: const Icon(Icons.menu_book),
                          label: const Text('Read Here'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    promptController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Manga Discovery Chatbot'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Search History',
            icon: const Icon(Icons.history),
            onPressed: showSearchHistory,
          ),
          IconButton(
            tooltip: 'Logout',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await Supabase.instance.client.auth.signOut();

              if (!mounted) return;

              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const AuthPage()),
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Ask naturally.\n\nExample:\n"a solo leveling like manhua or manga with darker plot"',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 18, color: Colors.white70),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.all(16),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      return buildBubble(messages[index]);
                    },
                  ),
          ),
          if (isLoading)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: CircularProgressIndicator(),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            color: const Color(0xFF12121A),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: promptController,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: 'Type your manga request...',
                      filled: true,
                      fillColor: const Color(0xFF1E1E2A),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onSubmitted: (_) => sendMessage(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: isLoading ? null : sendMessage,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
