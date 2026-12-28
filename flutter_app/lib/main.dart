import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

const apiBase = String.fromEnvironment(
  'API_URL',
  defaultValue: 'http://10.0.2.2:8000',
);

void main() => runApp(const CronApp());

class CronApp extends StatelessWidget {
  const CronApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'URL Cron Manager',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xFF2457C5), useMaterial3: true),
    home: const JobsPage(),
  );
}

class Api {
  static Future<List<dynamic>> jobs() async {
    final r = await http.get(Uri.parse('$apiBase/jobs'));
    if (r.statusCode != 200) throw Exception(r.body);
    return jsonDecode(r.body) as List<dynamic>;
  }
  static Future<List<dynamic>> runs() async {
    final r = await http.get(Uri.parse('$apiBase/runs'));
    if (r.statusCode != 200) throw Exception(r.body);
    return jsonDecode(r.body) as List<dynamic>;
  }
  static Future<void> save(Map<String, dynamic> data, [String? id]) async {
    final uri = Uri.parse('$apiBase/jobs${id == null ? '' : '/$id'}');
    final r = id == null
        ? await http.post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(data))
        : await http.put(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(data));
    if (r.statusCode < 200 || r.statusCode >= 300) throw Exception(r.body);
  }
  static Future<void> action(String id, {bool delete = false}) async {
    final r = delete
        ? await http.delete(Uri.parse('$apiBase/jobs/$id'))
        : await http.patch(Uri.parse('$apiBase/jobs/$id/toggle'));
    if (r.statusCode < 200 || r.statusCode >= 300) throw Exception(r.body);
  }
}

class JobsPage extends StatefulWidget {
  const JobsPage({super.key});
  @override
  State<JobsPage> createState() => _JobsPageState();
}

class _JobsPageState extends State<JobsPage> with SingleTickerProviderStateMixin {
  late final TabController tabs = TabController(length: 2, vsync: this);
  List<dynamic> jobs = [], runs = [];
  bool loading = true;
  String? error;

  @override
  void initState() { super.initState(); refresh(); }
  @override
  void dispose() { tabs.dispose(); super.dispose(); }

  Future<void> refresh() async {
    setState(() { loading = true; error = null; });
    try {
      final values = await Future.wait([Api.jobs(), Api.runs()]);
      if (!mounted) return;
      setState(() { jobs = values[0]; runs = values[1]; loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { error = e.toString(); loading = false; });
    }
  }

  Future<void> edit([Map<String, dynamic>? job]) async {
    final name = TextEditingController(text: job?['name'] ?? 'Scheduled URL');
    final url = TextEditingController(text: job?['url'] ?? '');
    final cron = TextEditingController(text: job?['cron'] ?? '*/15 * * * *');
    String method = job?['method'] ?? 'GET';
    bool enabled = job?['enabled'] ?? true;
    final ok = await showDialog<bool>(context: context, builder: (context) => StatefulBuilder(
      builder: (context, setDialog) => AlertDialog(
        title: Text(job == null ? 'Add URL job' : 'Edit URL job'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Job name')),
          TextField(controller: url, decoration: const InputDecoration(labelText: 'URL'), keyboardType: TextInputType.url),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: method, decoration: const InputDecoration(labelText: 'HTTP method'),
            items: ['GET','POST','PUT','PATCH','DELETE','HEAD'].map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
            onChanged: (v) => setDialog(() => method = v ?? 'GET'),
          ),
          TextField(controller: cron, decoration: const InputDecoration(
            labelText: 'Cron expression', hintText: '*/15 * * * *',
            helperText: 'Example: */15 * * * * = every 15 minutes',
          )),
          SwitchListTile(title: const Text('Enabled'), value: enabled, onChanged: (v) => setDialog(() => enabled = v)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
        ],
      ),
    ));
    if (ok == true) {
      try {
        await Api.save({'name': name.text.trim(), 'url': url.text.trim(), 'method': method,
          'cron': cron.text.trim(), 'enabled': enabled}, job?['id']);
        await refresh();
      } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'))); }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('URL Cron Manager'), actions: [
      IconButton(onPressed: refresh, icon: const Icon(Icons.refresh)),
    ], bottom: TabBar(controller: tabs, tabs: const [Tab(text: 'Jobs'), Tab(text: 'History')])),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => edit(), icon: const Icon(Icons.add), label: const Text('Add URL')),
    body: loading ? const Center(child: CircularProgressIndicator()) :
      error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Could not load data:\n$error'))) :
      TabBarView(controller: tabs, children: [
        RefreshIndicator(onRefresh: refresh, child: jobs.isEmpty
          ? ListView(children: const [SizedBox(height: 160), Center(child: Text('No jobs yet. Add your first URL.'))])
          : ListView.builder(padding: const EdgeInsets.only(bottom: 90), itemCount: jobs.length,
            itemBuilder: (context, i) {
              final j = jobs[i] as Map<String, dynamic>;
              return Card(margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: ListTile(
                title: Text(j['name'] ?? 'URL job'),
                subtitle: Text('${j['method']}  ${j['url']}\nCron: ${j['cron']}\nLast: ${j['last_run'] ?? 'Never'}  •  Next: ${j['next_run'] ?? 'Paused'}'),
                isThreeLine: true,
                trailing: PopupMenuButton<String>(onSelected: (v) async {
                  try {
                    if (v == 'edit') await edit(j);
                    if (v == 'toggle') await Api.action(j['id']);
                    if (v == 'delete') await Api.action(j['id'], delete: true);
                    await refresh();
                  } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'))); }
                }, itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'toggle', child: Text(j['enabled'] == true ? 'Pause' : 'Resume')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ]),
                leading: Icon(j['enabled'] == true ? Icons.schedule : Icons.pause_circle_outline,
                  color: j['enabled'] == true ? Colors.green : Colors.grey),
              ));
            })),
        RefreshIndicator(onRefresh: refresh, child: runs.isEmpty
          ? ListView(children: const [SizedBox(height: 160), Center(child: Text('No executions yet.'))])
          : ListView.builder(itemCount: runs.length, itemBuilder: (context, i) {
            final r = runs[i] as Map<String, dynamic>;
            return ListTile(
              leading: Icon(r['success'] == true ? Icons.check_circle : Icons.error,
                color: r['success'] == true ? Colors.green : Colors.red),
              title: Text(r['job_name'] ?? r['url'] ?? 'Execution'),
              subtitle: Text('${r['started_at']}\nHTTP: ${r['status_code'] ?? r['error'] ?? 'Unknown'}'),
              isThreeLine: true,
            );
          })),
      ]),
  );
}
