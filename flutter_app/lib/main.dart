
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
        theme: ThemeData(
          colorSchemeSeed: const Color(0xFF2457C5),
          useMaterial3: true,
        ),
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

  static Future<void> save(
    Map<String, dynamic> data, [
    String? id,
  ]) async {
    final uri = Uri.parse('$apiBase/jobs${id == null ? '' : '/$id'}');

    final r = id == null
        ? await http.post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(data),
          )
        : await http.put(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(data),
          );

    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw Exception(r.body);
    }
  }

  static Future<void> action(
    String id, {
    bool delete = false,
  }) async {
    final r = delete
        ? await http.delete(Uri.parse('$apiBase/jobs/$id'))
        : await http.patch(Uri.parse('$apiBase/jobs/$id/toggle'));

    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw Exception(r.body);
    }
  }
}

class JobsPage extends StatefulWidget {
  const JobsPage({super.key});

  @override
  State<JobsPage> createState() => _JobsPageState();
}

class _JobsPageState extends State<JobsPage>
    with SingleTickerProviderStateMixin {
  late final TabController tabs =
      TabController(length: 2, vsync: this);

  List<dynamic> jobs = [];
  List<dynamic> runs = [];

  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }

    try {
      final values = await Future.wait([
        Api.jobs(),
        Api.runs(),
      ]);

      if (!mounted) return;

      setState(() {
        jobs = values[0];
        runs = values[1];
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        error = e.toString();
        loading = false;
      });
    }
  }

  String formatDate(dynamic value) {
    if (value == null) return 'Never';

    try {
      final date = DateTime.parse(value.toString()).toLocal();
      return '${date.day.toString().padLeft(2, '0')}/'
          '${date.month.toString().padLeft(2, '0')}/'
          '${date.year} ${date.hour.toString().padLeft(2, '0')}:'
          '${date.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return value.toString();
    }
  }

  void message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  Future<void> edit([Map<String, dynamic>? job]) async {
    final name = TextEditingController(
      text: job?['name'] ?? 'Scheduled URL',
    );

    final url = TextEditingController(
      text: job?['url'] ?? '',
    );

    final token = TextEditingController();

    final customCron = TextEditingController(
      text: job?['cron'] ?? '*/15 * * * *',
    );

    String method = job?['method'] ?? 'GET';

    bool enabled = job?['enabled'] ?? true;

    bool bearerEnabled = job?['has_bearer_token'] == true;

    bool removeSavedToken = false;

    String schedule = job == null ? '15m' : 'custom';

    String timezone = job?['timezone'] ?? 'Asia/Kolkata';

    TimeOfDay selectedTime = const TimeOfDay(
      hour: 9,
      minute: 0,
    );

    int selectedWeekday = 1;
    int selectedMonthDay = 1;

    final weekdays = <String, int>{
      'Monday': 1,
      'Tuesday': 2,
      'Wednesday': 3,
      'Thursday': 4,
      'Friday': 5,
      'Saturday': 6,
      'Sunday': 7,
    };

    String makeCron() {
      final minute = selectedTime.minute;
      final hour = selectedTime.hour;

      switch (schedule) {
        case '1m':
          return '* * * * *';
        case '5m':
          return '*/5 * * * *';
        case '10m':
          return '*/10 * * * *';
        case '15m':
          return '*/15 * * * *';
        case '30m':
          return '*/30 * * * *';
        case 'hourly':
          return '0 * * * *';
        case 'daily':
          return '$minute $hour * * *';
        case 'weekly':
          // Cron uses Sunday = 0.
          final cronDay = selectedWeekday % 7;
          return '$minute $hour * * $cronDay';
        case 'monthly':
          return '$minute $hour $selectedMonthDay * *';
        case 'custom':
          return customCron.text.trim();
        default:
          return '*/15 * * * *';
      }
    }

    final scheduleOptions = <String, String>{
      '1m': 'Every minute',
      '5m': 'Every 5 minutes',
      '10m': 'Every 10 minutes',
      '15m': 'Every 15 minutes',
      '30m': 'Every 30 minutes',
      'hourly': 'Every hour',
      'daily': 'Every day',
      'weekly': 'Every week',
      'monthly': 'Every month',
      'custom': 'Custom cron expression',
    };

    final timezones = [
      'Asia/Kolkata',
      'UTC',
      'Asia/Dubai',
      'Asia/Singapore',
      'Asia/Tokyo',
      'Europe/London',
      'Europe/Paris',
      'America/New_York',
      'America/Los_Angeles',
    ];

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) {
          return AlertDialog(
            title: Text(
              job == null ? 'Add URL job' : 'Edit URL job',
            ),
            content: SizedBox(
              width: 450,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: name,
                      decoration: const InputDecoration(
                        labelText: 'Job name',
                        prefixIcon: Icon(Icons.label_outline),
                      ),
                    ),

                    const SizedBox(height: 12),

                    TextField(
                      controller: url,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Target URL',
                        hintText: 'https://example.com/api',
                        prefixIcon: Icon(Icons.link),
                      ),
                    ),

                    const SizedBox(height: 12),

                    DropdownButtonFormField<String>(
                      value: method,
                      decoration: const InputDecoration(
                        labelText: 'HTTP method',
                      ),
                      items: [
                        'GET',
                        'POST',
                        'PUT',
                        'PATCH',
                        'DELETE',
                        'HEAD',
                      ].map((m) {
                        return DropdownMenuItem(
                          value: m,
                          child: Text(m),
                        );
                      }).toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setDialog(() => method = v);
                        }
                      },
                    ),

                    const SizedBox(height: 22),

                    const Text(
                      'SCHEDULE',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),

                    const SizedBox(height: 10),

                    DropdownButtonFormField<String>(
                      value: schedule,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Run frequency',
                        prefixIcon: Icon(Icons.schedule),
                      ),
                      items: scheduleOptions.entries.map((e) {
                        return DropdownMenuItem(
                          value: e.key,
                          child: Text(e.value),
                        );
                      }).toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setDialog(() => schedule = v);
                        }
                      },
                    ),

                    if (schedule == 'daily' ||
                        schedule == 'weekly' ||
                        schedule == 'monthly') ...[
                      const SizedBox(height: 14),

                      OutlinedButton.icon(
                        icon: const Icon(Icons.access_time),
                        label: Text(
                          'Time: ${selectedTime.format(context)}',
                        ),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: selectedTime,
                          );

                          if (picked != null) {
                            setDialog(() => selectedTime = picked);
                          }
                        },
                      ),
                    ],

                    if (schedule == 'weekly') ...[
                      const SizedBox(height: 12),

                      DropdownButtonFormField<int>(
                        value: selectedWeekday,
                        decoration: const InputDecoration(
                          labelText: 'Day of the week',
                        ),
                        items: weekdays.entries.map((e) {
                          return DropdownMenuItem(
                            value: e.value,
                            child: Text(e.key),
                          );
                        }).toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setDialog(() => selectedWeekday = v);
                          }
                        },
                      ),
                    ],

                    if (schedule == 'monthly') ...[
                      const SizedBox(height: 12),

                      DropdownButtonFormField<int>(
                        value: selectedMonthDay,
                        decoration: const InputDecoration(
                          labelText: 'Day of the month',
                        ),
                        items: List.generate(31, (i) => i + 1).map((d) {
                          return DropdownMenuItem(
                            value: d,
                            child: Text('Day $d'),
                          );
                        }).toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setDialog(() => selectedMonthDay = v);
                          }
                        },
                      ),
                    ],

                    if (schedule == 'custom') ...[
                      const SizedBox(height: 12),

                      TextField(
                        controller: customCron,
                        decoration: const InputDecoration(
                          labelText: 'Cron expression',
                          hintText: '*/15 * * * *',
                          helperText:
                              'Minute Hour Day Month Weekday',
                        ),
                      ),

                      const SizedBox(height: 6),

                      const Text(
                        'Example: */15 * * * * = Every 15 minutes',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],

                    const SizedBox(height: 14),

                    DropdownButtonFormField<String>(
                      value: timezone,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Timezone',
                        prefixIcon: Icon(Icons.public),
                      ),
                      items: timezones.map((tz) {
                        return DropdownMenuItem(
                          value: tz,
                          child: Text(tz),
                        );
                      }).toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setDialog(() => timezone = v);
                        }
                      },
                    ),

                    const SizedBox(height: 22),

                    const Divider(),

                    const Text(
                      'AUTHENTICATION',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),

                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Bearer Token'),
                      subtitle: const Text(
                        'Send an Authorization header with this request',
                      ),
                      value: bearerEnabled,
                      onChanged: (v) {
                        setDialog(() {
                          bearerEnabled = v;
                          if (!v) {
                            removeSavedToken = true;
                          } else {
                            removeSavedToken = false;
                          }
                        });
                      },
                    ),

                    if (bearerEnabled) ...[
                      TextField(
                        controller: token,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: 'Bearer Token',
                          hintText: job != null &&
                                  job['has_bearer_token'] == true
                              ? 'Saved token retained if left blank'
                              : 'Enter your API token',
                          prefixIcon: const Icon(Icons.key),
                          helperText:
                              'The token is stored on the backend and never returned by the API.',
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),

                    const Divider(),

                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Enabled'),
                      subtitle: const Text(
                        'Automatically execute this scheduled job',
                      ),
                      value: enabled,
                      onChanged: (v) {
                        setDialog(() => enabled = v);
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, true),
                child: const Text('Save Job'),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true) {
      try {
        final cron = makeCron();

        if (name.text.trim().isEmpty) {
          throw Exception('Enter a job name');
        }

        if (url.text.trim().isEmpty) {
          throw Exception('Enter a target URL');
        }

        if (schedule == 'custom' && cron.isEmpty) {
          throw Exception('Enter a cron expression');
        }

        final data = <String, dynamic>{
          'name': name.text.trim(),
          'url': url.text.trim(),
          'method': method,
          'cron': cron,
          'enabled': enabled,
          'timezone': timezone,
          'clear_bearer_token':
              job?['has_bearer_token'] == true &&
                  !bearerEnabled,
        };

        if (bearerEnabled && token.text.trim().isNotEmpty) {
          data['bearer_token'] = token.text.trim();
        }

        await Api.save(data, job?['id']);

        if (mounted) {
          message('Job saved successfully');
        }

        await refresh();
      } catch (e) {
        if (mounted) message(e.toString());
      }
    }

    name.dispose();
    url.dispose();
    token.dispose();
    customCron.dispose();
  }

  Widget jobsTab() {
    if (jobs.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 160),
          Center(child: Text('No jobs yet. Add your first URL.')),
        ],
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 90),
      itemCount: jobs.length,
      itemBuilder: (context, i) {
        final j = jobs[i] as Map<String, dynamic>;

        final active = j['enabled'] == true;

        return Card(
          margin: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 6,
          ),
          child: ListTile(
            leading: Icon(
              active
                  ? Icons.schedule
                  : Icons.pause_circle_outline,
              color: active ? Colors.green : Colors.grey,
            ),
            title: Text(j['name'] ?? 'URL job'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 5),
                Text('${j['method']}  ${j['url']}'),
                Text('Cron: ${j['cron']}'),
                Text('Timezone: ${j['timezone'] ?? 'UTC'}'),
                Text(
                  'Last run: ${formatDate(j['last_run'])}',
                ),
                Text(
                  'Next run: ${active ? formatDate(j['next_run']) : 'Paused'}',
                ),
                if (j['has_bearer_token'] == true)
                  const Padding(
                    padding: EdgeInsets.only(top: 5),
                    child: Row(
                      children: [
                        Icon(
                          Icons.lock,
                          size: 14,
                          color: Colors.green,
                        ),
                        SizedBox(width: 5),
                        Text(
                          'Bearer authentication enabled',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.green,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            isThreeLine: true,
            trailing: PopupMenuButton<String>(
              onSelected: (v) async {
                try {
                  if (v == 'edit') {
                    await edit(j);
                    return;
                  }

                  if (v == 'toggle') {
                    await Api.action(j['id']);
                  }

                  if (v == 'delete') {
                    await Api.action(
                      j['id'],
                      delete: true,
                    );
                  }

                  await refresh();
                } catch (e) {
                  if (mounted) message(e.toString());
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'edit',
                  child: Text('Edit'),
                ),
                PopupMenuItem(
                  value: 'toggle',
                  child: Text(active ? 'Pause' : 'Resume'),
                ),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget historyTab() {
    if (runs.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 160),
          Center(child: Text('No executions yet.')),
        ],
      );
    }

    return ListView.builder(
      itemCount: runs.length,
      itemBuilder: (context, i) {
        final r = runs[i] as Map<String, dynamic>;

        final success = r['success'] == true;

        return ListTile(
          leading: Icon(
            success ? Icons.check_circle : Icons.error,
            color: success ? Colors.green : Colors.red,
          ),
          title: Text(
            r['job_name'] ?? r['url'] ?? 'Execution',
          ),
          subtitle: Text(
            '${formatDate(r['started_at'])}\n'
            'HTTP: ${r['status_code'] ?? r['error'] ?? 'Unknown'}',
          ),
          isThreeLine: true,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('URL Cron Manager'),
        actions: [
          IconButton(
            onPressed: refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: tabs,
          tabs: const [
            Tab(text: 'Jobs'),
            Tab(text: 'History'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add URL'),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Could not load data:\n$error'),
                  ),
                )
              : TabBarView(
                  controller: tabs,
                  children: [
                    RefreshIndicator(
                      onRefresh: refresh,
                      child: jobsTab(),
                    ),
                    RefreshIndicator(
                      onRefresh: refresh,
                      child: historyTab(),
                    ),
                  ],
                ),
    );
  }
}
