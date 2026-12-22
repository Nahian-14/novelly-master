import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../main_page/book_detail.dart';
import '../main_page/novelly_bottom_navigation.dart';
import '../main_page/writer_profile.dart';
import '../services/content_api.dart';
import '../social/open_profile.dart';
import '../social/profile_picker.dart';
import '../widgets/image_provider_for_path.dart';

const Color _ink = Color(0xFF173B43);
const Color _deepInk = Color(0xFF12343B);
const Color _gold = Color(0xFFC89543);
const Color _muted = Color(0xFF6E787A);
const Color _line = Color(0x1F173B43);
const Color _paper = Color(0xFFFAF7F2);
const Color _card = Color(0xFFFFFFFF);

@immutable
class PublisherBookRecord {
  const PublisherBookRecord({
    required this.id,
    required this.title,
    required this.author,
    required this.year,
    this.description = '',
    this.genre = '',
    this.pageCount = '',
    this.goodreadsLink = '',
    this.isbn = '',
    this.publication = '',
    this.imagePath,
    this.imageBytes,
    this.status = 'draft',
    this.authorUid = '',
    this.source = 'publisher',
    this.detail,
  });

  /// Registered writer credited as author ('' when only a name was typed).
  final String authorUid;

  /// 'publisher' for books added here, 'writer' for books a writer published
  /// under this publisher's name (read-only here; opens its details page).
  final String source;
  final BookDetail? detail;
  bool get isFromWriter => source == 'writer';

  final String id;
  final String title;
  final String author;
  final String year;
  final String description;
  final String genre;
  final String pageCount;
  final String goodreadsLink;
  final String isbn;
  final String publication;
  final String? imagePath;
  final Uint8List? imageBytes;
  final String status;
}

@immutable
class PublisherAuthorRecord {
  const PublisherAuthorRecord({
    required this.id,
    required this.name,
    required this.about,
    this.uid,
  });

  final String id;
  final String name;
  final String about;

  /// Account id when this author is a registered Novelly user (opens their profile).
  final String? uid;
}

enum ManuscriptDealStage { submitted, underReview, contractOffered, inPrint }

class ManuscriptDeal {
  ManuscriptDeal({
    required this.id,
    required this.title,
    required this.authorName,
    required this.stage,
    required this.genre,
    required this.contractAmount,
    this.notes = '',
  });

  final String id;
  final String title;
  final String authorName;
  ManuscriptDealStage stage;
  final String genre;
  final String contractAmount;
  final String notes;
}

class PublisherWorkspaceStore {
  PublisherWorkspaceStore._();

  static final Map<String, PublisherWorkspaceStore> _workspaces = {};
  static int _nextRecordId = 0;

  static PublisherWorkspaceStore forAccount(String accountId) {
    final normalizedId = accountId.trim();
    if (normalizedId.isEmpty) {
      throw ArgumentError.value(accountId, 'accountId', 'Must not be empty');
    }
    return _workspaces.putIfAbsent(normalizedId, PublisherWorkspaceStore._);
  }

  final List<PublisherBookRecord> books = [];
  final List<PublisherAuthorRecord> authors = [];
  final List<ManuscriptDeal> deals = [];

  static List<String> get authorDirectory {
    final namesByKey = <String, String>{};
    for (final workspace in _workspaces.values) {
      for (final book in workspace.books) {
        final name = book.author.trim();
        if (name.isNotEmpty) {
          namesByKey.putIfAbsent(name.toLowerCase(), () => name);
        }
      }
    }
    return namesByKey.values.toList()..sort();
  }

  static void resetForTesting() {
    _workspaces.clear();
    _nextRecordId = 0;
  }

  String createBookId() => 'book-${_nextRecordId++}';
  String createAuthorId() => 'author-${_nextRecordId++}';
  String createDealId() => 'deal-${_nextRecordId++}';
}

/// A registered writer returned by the author search.
class AuthorSuggestion {
  const AuthorSuggestion({required this.uid, required this.name, this.imageUrl});
  final String uid;
  final String name;
  final String? imageUrl;
}

typedef AuthorSearch = Future<List<AuthorSuggestion>> Function(String query);

/// Searches registered writers on the backend (partial names match).
Future<List<AuthorSuggestion>> searchRegisteredWriters(String query) async {
  final path = query.isEmpty
      ? '/api/profiles?role=Writer'
      : '/api/profiles?role=Writer&q=${Uri.encodeQueryComponent(query)}';
  final result = await ContentApi().get(path);
  if (result is! List) {
    throw const ContentApiException('The backend returned an invalid response.');
  }
  return result
      .whereType<Map<String, dynamic>>()
      .where((item) => item['uid'] is String && item['name'] is String)
      .map(
        (item) => AuthorSuggestion(
          uid: item['uid'] as String,
          name: item['name'] as String,
          imageUrl: item['profileImageUrl'] is String
              ? item['profileImageUrl'] as String
              : null,
        ),
      )
      .toList();
}

class PublisherDashboardScreen extends StatefulWidget {
  const PublisherDashboardScreen({super.key, this.authorSearch});

  /// Overridable so tests can search without a backend.
  final AuthorSearch? authorSearch;

  @override
  State<PublisherDashboardScreen> createState() =>
      _PublisherDashboardScreenState();
}

class _PublisherDashboardScreenState extends State<PublisherDashboardScreen> {
  final String _accountId = WriterProfileScreen.currentUser.accountId;
  late final PublisherWorkspaceStore _workspace;
  final _bookFormKey = GlobalKey<FormState>();
  final _bookTitle = TextEditingController();
  final _bookAuthor = TextEditingController();
  String? _bookAuthorUid;
  String _bookAuthorPicked = '';
  final _bookDescription = TextEditingController();
  final _bookPages = TextEditingController();
  final _bookGoodreads = TextEditingController();
  final _bookIsbn = TextEditingController();
  final _bookPublication = TextEditingController();
  final _bookYear = TextEditingController();
  String? _bookGenre;
  String? _bookImagePath;
  Uint8List? _bookImageBytes;
  String? _editingBookId;
  bool _addingBook = false;
  bool get _authorized =>
      WriterProfileScreen.currentUser.isPublisher &&
      _accountId.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_authorized) {
      _workspace = PublisherWorkspaceStore.forAccount(_accountId);
      _loadWorkspace();
    }
  }

  @override
  void dispose() {
    _bookTitle.dispose();
    _bookAuthor.dispose();
    _bookDescription.dispose();
    _bookPages.dispose();
    _bookGoodreads.dispose();
    _bookIsbn.dispose();
    _bookPublication.dispose();
    _bookYear.dispose();
    super.dispose();
  }

  void _addBook() {
    _clearBookForm();
    setState(() => _addingBook = true);
  }

  void _startEditingBook(PublisherBookRecord book) {
    _bookTitle.text = book.title;
    _bookAuthor.text = book.author;
    _bookAuthorUid = book.authorUid.isEmpty ? null : book.authorUid;
    _bookAuthorPicked = book.author;
    _bookDescription.text = book.description;
    _bookPages.text = book.pageCount;
    _bookGoodreads.text = book.goodreadsLink;
    _bookIsbn.text = book.isbn;
    _bookPublication.text = book.publication;
    _bookYear.text = book.year;
    _bookGenre = book.genre.isEmpty ? null : book.genre;
    _bookImagePath = book.imagePath;
    _bookImageBytes = book.imageBytes;
    _editingBookId = book.id;
    setState(() => _addingBook = true);
  }

  void _clearBookForm() {
    _bookTitle.clear();
    _bookAuthor.clear();
    _bookAuthorUid = null;
    _bookAuthorPicked = '';
    _bookDescription.clear();
    _bookPages.clear();
    _bookGoodreads.clear();
    _bookIsbn.clear();
    _bookPublication.clear();
    _bookYear.clear();
    _bookGenre = null;
    _bookImagePath = null;
    _bookImageBytes = null;
    _editingBookId = null;
  }

  Future<void> _saveBook() async {
    if (!_bookFormKey.currentState!.validate()) return;
    final api = ContentApi();
    final bookData = <String, dynamic>{
      'title': _bookTitle.text.trim(),
      'author': _bookAuthor.text.trim(),
      // The link only holds while the name still is the picked writer's.
      'authorUid':
          _bookAuthorUid != null &&
              _bookAuthor.text.trim() == _bookAuthorPicked
          ? _bookAuthorUid
          : '',
      'year': _bookYear.text.trim(),
      'description': _bookDescription.text.trim(),
      'genre': _bookGenre ?? '',
      'pageCount': _bookPages.text.trim(),
      'goodreadsLink': _bookGoodreads.text.trim(),
      'isbn': _bookIsbn.text.trim(),
      'publication': _bookPublication.text.trim(),
      ...await api.imagePayload('imageBase64', _bookImagePath),
    };
    try {
      final response = _editingBookId == null
          ? await api.post('/api/publisher-books', bookData)
          : await api.put(
              '/api/publisher-books/${Uri.encodeComponent(_editingBookId!)}',
              bookData,
            );
      if (response is! Map<String, dynamic>) {
        throw const ContentApiException(
          'The backend returned an invalid publisher book.',
        );
      }
      final book = _publisherBookFromJson(response);
      if (!mounted) return;
      setState(() {
        final index = _workspace.books.indexWhere((item) => item.id == book.id);
        if (index < 0) {
          _workspace.books.insert(0, book);
        } else {
          _workspace.books[index] = book;
        }
        _addingBook = false;
        _clearBookForm();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Book saved as a private draft.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save publisher book: $error')),
      );
    }
  }

  Future<void> _pickBookAuthor() async {
    final picked = await pickRegisteredProfile(
      context,
      role: 'Writer',
      title: 'Choose the author',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _bookAuthor.text = picked.name;
      _bookAuthorUid = picked.uid;
      _bookAuthorPicked = picked.name;
    });
  }

  BookDetail _writerBookDetail(Map<String, dynamic> json) {
    String text(String key) => json[key] is String ? json[key] as String : '';
    final imageUrl = json['imageUrl'];
    final rating = json['ratingAverage'];
    return BookDetail(
      title: text('title'),
      author: text('author').isEmpty ? 'Unknown author' : text('author'),
      rating: rating is num ? rating.toDouble() : 0,
      id: text('id').isEmpty ? null : text('id'),
      creatorUid: text('authorUid').isEmpty ? null : text('authorUid'),
      isPublished: true,
      reviewCount: json['ratingCount'] is int ? json['ratingCount'] as int : 0,
      pageCount: json['pageCount'] is int ? json['pageCount'] as int : null,
      genres: text('genre').isEmpty ? const [] : [text('genre')],
      description: text('description'),
      coverImagePath: imageUrl is String ? ContentApi().absoluteUrl(imageUrl) : null,
      isbn: text('isbn').isEmpty ? null : text('isbn'),
      publication: text('publication').isEmpty ? null : text('publication'),
      goodreadsLink: text('goodreadsLink').isEmpty
          ? null
          : text('goodreadsLink'),
      reviews: const [],
    );
  }

  PublisherBookRecord _publisherBookFromJson(Map<String, dynamic> json) {
    final imageBase64 = json['imageBase64'];
    final imageUrl = json['imageUrl'];
    final api = ContentApi();
    final fromWriter = json['source'] == 'writer';
    return PublisherBookRecord(
      authorUid: json['authorUid'] is String ? json['authorUid'] as String : '',
      source: fromWriter ? 'writer' : 'publisher',
      detail: fromWriter ? _writerBookDetail(json) : null,
      id: json['id'] is String ? json['id'] as String : '',
      title: json['title'] is String ? json['title'] as String : '',
      author: json['author'] is String ? json['author'] as String : '',
      year: json['year'] is String ? json['year'] as String : '',
      description: json['description'] is String
          ? json['description'] as String
          : '',
      genre: json['genre'] is String ? json['genre'] as String : '',
      pageCount: json['pageCount'] is String ? json['pageCount'] as String : '',
      goodreadsLink: json['goodreadsLink'] is String
          ? json['goodreadsLink'] as String
          : '',
      isbn: json['isbn'] is String ? json['isbn'] as String : '',
      publication: json['publication'] is String
          ? json['publication'] as String
          : '',
      imagePath: imageUrl is String ? api.absoluteUrl(imageUrl) : null,
      imageBytes: imageBase64 is String ? base64Decode(imageBase64) : null,
      status: json['status'] is String ? json['status'] as String : 'draft',
    );
  }

  Future<void> _loadWorkspace() async {
    try {
      final api = ContentApi();
      final results = await Future.wait<Object?>([
        api.get('/api/publisher-books/mine'),
        api.get('/api/publisher/workspace'),
      ]);
      if (results[0] is! List || results[1] is! Map<String, dynamic>) {
        throw const ContentApiException(
          'The backend returned an invalid publisher workspace.',
        );
      }
      final books = (results[0] as List)
          .whereType<Map<String, dynamic>>()
          .map(_publisherBookFromJson)
          .toList();
      final data = results[1] as Map<String, dynamic>;
      final authors = (data['authors'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(
            (author) => PublisherAuthorRecord(
              id: author['id'] is String ? author['id'] as String : '',
              name: author['name'] is String ? author['name'] as String : '',
              about: author['about'] is String ? author['about'] as String : '',
              uid: author['uid'] is String && (author['uid'] as String).isNotEmpty
                  ? author['uid'] as String
                  : null,
            ),
          )
          .toList();
      final deals = (data['deals'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(_dealFromJson)
          .toList();
      if (!mounted) return;
      setState(() {
        _workspace.books
          ..clear()
          ..addAll(books);
        _workspace.authors
          ..clear()
          ..addAll(authors);
        _workspace.deals
          ..clear()
          ..addAll(deals);
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load publisher data: $error')),
      );
    }
  }

  ManuscriptDeal _dealFromJson(Map<String, dynamic> json) {
    final stageName = json['stage'];
    final stage = ManuscriptDealStage.values.firstWhere(
      (value) => value.name == stageName,
      orElse: () => ManuscriptDealStage.submitted,
    );
    return ManuscriptDeal(
      id: json['id'] is String ? json['id'] as String : '',
      title: json['title'] is String ? json['title'] as String : '',
      authorName: json['authorName'] is String
          ? json['authorName'] as String
          : '',
      stage: stage,
      genre: json['genre'] is String ? json['genre'] as String : '',
      contractAmount: json['contractAmount'] is String
          ? json['contractAmount'] as String
          : '',
      notes: json['notes'] is String ? json['notes'] as String : '',
    );
  }

  Future<void> _persistPrivateWorkspace() async {
    try {
      await ContentApi().post('/api/publisher/workspace', {
        'workspace': {
          'authors': _workspace.authors
              .map(
                (author) => {
                  'id': author.id,
                  'name': author.name,
                  'about': author.about,
                  if (author.uid != null) 'uid': author.uid,
                },
              )
              .toList(),
          'deals': _workspace.deals
              .map(
                (deal) => {
                  'id': deal.id,
                  'title': deal.title,
                  'authorName': deal.authorName,
                  'stage': deal.stage.name,
                  'genre': deal.genre,
                  'contractAmount': deal.contractAmount,
                  'notes': deal.notes,
                },
              )
              .toList(),
        },
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save publisher workspace: $error')),
      );
    }
  }

  Future<void> _pickBookImage() async {
    final image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    if (image != null && mounted) {
      final bytes = await image.readAsBytes();
      setState(() {
        _bookImagePath = image.path;
        _bookImageBytes = bytes;
      });
    }
  }

  Future<void> _editBook(PublisherBookRecord book) async {
    _startEditingBook(book);
  }

  Future<void> _manageBook(PublisherBookRecord book) async {
    final detail = book.detail;
    if (book.isFromWriter && detail != null) {
      // Published by a writer under this publisher: view only.
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => BookDetailScreen(book: detail)),
      );
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(book.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'close'),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'edit'),
            child: const Text('Edit book'),
          ),
          if (book.status != 'published')
            TextButton(
              onPressed: () => Navigator.pop(context, 'publish'),
              child: const Text('Publish book'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text('Remove book'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'edit') {
      _editBook(book);
    } else if (action == 'publish') {
      try {
        final response = await ContentApi().patch(
          '/api/publisher-books/${Uri.encodeComponent(book.id)}/publish',
        );
        if (response is! Map<String, dynamic>) {
          throw const ContentApiException(
            'The backend returned an invalid publisher book.',
          );
        }
        final publishedBook = _publisherBookFromJson(response);
        if (!mounted) return;
        setState(() {
          final index = _workspace.books.indexWhere(
            (item) => item.id == publishedBook.id,
          );
          if (index >= 0) _workspace.books[index] = publishedBook;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Book published and visible to everyone.'),
          ),
        );
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not publish the book: $error')),
        );
      }
    } else if (action == 'delete') {
      try {
        await ContentApi().delete(
          '/api/publisher-books/${Uri.encodeComponent(book.id)}',
        );
        if (mounted) {
          setState(
            () => _workspace.books.removeWhere((item) => item.id == book.id),
          );
        }
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not remove the book: $error')),
        );
      }
    }
  }

  Future<void> _addAuthor() async {
    final pick = await showDialog<_AuthorPick>(
      context: context,
      builder: (_) => _PublisherAuthorSearchDialog(
        search: widget.authorSearch ?? searchRegisteredWriters,
        addedNames: _workspace.authors.map((author) => author.name),
        addedUids: _workspace.authors.map((author) => author.uid ?? ''),
      ),
    );
    if (pick == null || !mounted) return;
    final alreadyAdded = _workspace.authors.any(
      (author) =>
          (pick.uid != null && author.uid == pick.uid) ||
          author.name.trim().toLowerCase() == pick.name.toLowerCase(),
    );
    if (alreadyAdded) return;
    setState(() {
      _workspace.authors.insert(
        0,
        PublisherAuthorRecord(
          id: _workspace.createAuthorId(),
          name: pick.name,
          about: '',
          uid: pick.uid,
        ),
      );
    });
    await _persistPrivateWorkspace();
  }

  Future<void> _editAuthor(PublisherAuthorRecord author) async {
    final updated = await showDialog<PublisherAuthorRecord>(
      context: context,
      builder: (_) => _PublisherAuthorDialog(author: author),
    );
    if (updated == null || !mounted) return;
    final index = _workspace.authors.indexWhere((item) => item.id == author.id);
    if (index < 0) return;
    setState(() {
      _workspace.authors[index] = PublisherAuthorRecord(
        id: author.id,
        name: updated.name,
        about: updated.about,
        uid: author.uid,
      );
    });
    await _persistPrivateWorkspace();
  }

  void _navigate(NovellyNavigationDestination destination) {
    handleNovellyNavigation(
      context: context,
      currentDestination: NovellyNavigationDestination.library,
      targetDestination: destination,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_authorized) {
      return Scaffold(
        backgroundColor: _paper,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, color: _deepInk, size: 42),
                  const SizedBox(height: 12),
                  const Text(
                    'Publisher access required',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Back'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _paper,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFAF8F1), _paper, Color(0xFFEFECE2)],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 600;
              final padding = (constraints.maxWidth * .03).clamp(18.0, 32.0);
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _card.withValues(alpha: .52),
                      borderRadius: BorderRadius.circular(25),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            padding: EdgeInsets.fromLTRB(
                              padding,
                              10,
                              padding,
                              18,
                            ),
                            child: _addingBook
                                ? _addBookForm(compact)
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _buildHeader(compact),
                                      SizedBox(height: compact ? 21 : 25),
                                      _buildCollectionHeader(compact),
                                      const SizedBox(height: 15),
                                      if (_workspace.books.isEmpty)
                                        _emptyBooks()
                                      else
                                        _bookGrid(
                                          constraints.maxWidth,
                                          compact,
                                        ),
                                      const SizedBox(height: 9),
                                      _addAction(
                                        label: 'Add book',
                                        onPressed: _addBook,
                                      ),
                                      const SizedBox(height: 23),
                                      Container(height: 1, color: _line),
                                      SizedBox(height: compact ? 20 : 25),
                                      _buildManuscriptDealTracker(compact),
                                      const SizedBox(height: 23),
                                      Container(height: 1, color: _line),
                                      SizedBox(height: compact ? 20 : 25),
                                      _buildAuthorsHeader(compact),
                                      const SizedBox(height: 14),
                                      if (_workspace.authors.isEmpty)
                                        _emptyAuthors()
                                      else
                                        _authorGrid(
                                          constraints.maxWidth,
                                          compact,
                                        ),
                                      const SizedBox(height: 8),
                                      _addAction(
                                        label: 'Add author',
                                        onPressed: _addAuthor,
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                        if (!_addingBook)
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              padding,
                              0,
                              padding,
                              10,
                            ),
                            child: NovellyBottomNavigation(
                              libraryLabel: 'My Publishing',
                              selectedDestination:
                                  NovellyNavigationDestination.library,
                              compact: compact,
                              onDestinationSelected: _navigate,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildManuscriptDealTracker(bool compact) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Manuscript Deal Tracker ✍️ ➔ 🏢',
                style: TextStyle(
                  color: _ink,
                  fontFamily: 'Georgia',
                  fontSize: compact ? 20 : 24,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '${_workspace.deals.length} deals',
              style: const TextStyle(color: _gold, fontSize: 16),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Column(
          children: _workspace.deals
              .map((deal) => _buildDealCard(deal, compact))
              .toList(),
        ),
      ],
    );
  }

  Widget _buildDealCard(ManuscriptDeal deal, bool compact) {
    final stageLabels = {
      ManuscriptDealStage.submitted: 'Submitted 📥',
      ManuscriptDealStage.underReview: 'Under Review 🔍',
      ManuscriptDealStage.contractOffered: 'Contract Offered 📄',
      ManuscriptDealStage.inPrint: 'In Print 🖨️',
    };
    final stageColors = {
      ManuscriptDealStage.submitted: Colors.blue,
      ManuscriptDealStage.underReview: Colors.orange,
      ManuscriptDealStage.contractOffered: _gold,
      ManuscriptDealStage.inPrint: Colors.green,
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  deal.title,
                  style: const TextStyle(
                    color: _ink,
                    fontFamily: 'Georgia',
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: stageColors[deal.stage]!.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: stageColors[deal.stage]!),
                ),
                child: Text(
                  stageLabels[deal.stage]!,
                  style: TextStyle(
                    color: stageColors[deal.stage],
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'by ${deal.authorName} • ${deal.genre} • Est. Value: ${deal.contractAmount}',
            style: const TextStyle(color: _muted, fontSize: 13),
          ),
          if (deal.notes.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Notes: ${deal.notes}',
              style: const TextStyle(
                color: _ink,
                fontSize: 12,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              if (deal.stage != ManuscriptDealStage.submitted)
                TextButton(
                  onPressed: () {
                    setState(() {
                      final prev =
                          ManuscriptDealStage.values[deal.stage.index - 1];
                      deal.stage = prev;
                    });
                    _persistPrivateWorkspace();
                  },
                  child: const Text('⬅️ Move Back'),
                ),
              if (deal.stage != ManuscriptDealStage.inPrint)
                ElevatedButton(
                  onPressed: () {
                    setState(() {
                      final next =
                          ManuscriptDealStage.values[deal.stage.index + 1];
                      deal.stage = next;
                    });
                    _persistPrivateWorkspace();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _deepInk,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Advance Stage ➔'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _addBookForm(bool compact) => Form(
    key: _bookFormKey,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _editingBookId == null ? 'Add a New Book' : 'Edit Book',
                style: const TextStyle(
                  color: _ink,
                  fontFamily: 'Georgia',
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Cancel',
              onPressed: () => setState(() {
                _addingBook = false;
                _clearBookForm();
              }),
              icon: const Icon(Icons.close_rounded, color: _ink),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                children: [
                  _bookField(
                    Icons.menu_book_outlined,
                    'Title',
                    'Enter book title',
                    _bookTitle,
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Enter a book title'
                        : null,
                  ),
                  _bookField(
                    Icons.description_outlined,
                    'Description',
                    'Write description',
                    _bookDescription,
                    lines: 3,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            _imagePicker(compact),
          ],
        ),
        _bookField(
          Icons.person_outline,
          'Author',
          'Enter author name',
          _bookAuthor,
          validator: (value) => value == null || value.trim().isEmpty
              ? 'Enter an author name'
              : null,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextButton.icon(
              onPressed: _pickBookAuthor,
              icon: const Icon(Icons.person_search_outlined, size: 18),
              label: Text(
                _bookAuthorUid != null &&
                        _bookAuthor.text.trim() == _bookAuthorPicked
                    ? 'Linked to a registered writer · change'
                    : 'Choose registered writer',
              ),
            ),
          ),
        ),
        _bookField(
          Icons.sell_outlined,
          'Genre',
          'Select genre',
          null,
          isGenre: true,
        ),
        _bookField(
          Icons.book_outlined,
          'Page',
          'Enter number of pages',
          _bookPages,
          keyboard: TextInputType.number,
        ),
        _bookField(
          Icons.link,
          'Goodreads Link',
          'Paste goodreads link',
          _bookGoodreads,
          keyboard: TextInputType.url,
        ),
        _bookField(
          Icons.numbers,
          'ISBN Number',
          'Enter ISBN number',
          _bookIsbn,
        ),
        _bookField(
          Icons.account_balance_outlined,
          'Publication',
          'Enter publication name',
          _bookPublication,
        ),
        _bookField(
          Icons.calendar_today_outlined,
          'Publication Year',
          'Enter publication year',
          _bookYear,
          keyboard: TextInputType.number,
          validator: (value) => value == null || value.trim().isEmpty
              ? 'Enter a publication year'
              : null,
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 48,
          child: FilledButton.icon(
            onPressed: _saveBook,
            icon: const Icon(Icons.add_circle_outline),
            label: Text(_editingBookId == null ? 'Add Book' : 'Save Book'),
            style: FilledButton.styleFrom(
              backgroundColor: _deepInk,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _imagePicker(bool compact) => InkWell(
    onTap: _pickBookImage,
    borderRadius: BorderRadius.circular(10),
    child: Container(
      width: compact ? 78 : 96,
      height: 108,
      decoration: BoxDecoration(
        border: Border.all(color: _gold),
        borderRadius: BorderRadius.circular(10),
        image: _bookImageBytes != null || _bookImagePath != null
            ? DecorationImage(
                image: _bookImageBytes != null
                    ? MemoryImage(_bookImageBytes!)
                    : imageProviderForPath(_bookImagePath!),
                fit: BoxFit.cover,
              )
            : null,
      ),
      child: _bookImagePath == null
          ? const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.add_photo_alternate_outlined, color: _gold),
                SizedBox(height: 5),
                Text(
                  'Add Image',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF9C641D), fontSize: 12),
                ),
              ],
            )
          : null,
    ),
  );

  Widget _bookField(
    IconData icon,
    String label,
    String hint,
    TextEditingController? controller, {
    int lines = 1,
    TextInputType? keyboard,
    bool isGenre = false,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 36,
          height: 36,
          margin: const EdgeInsets.only(right: 11),
          decoration: const BoxDecoration(
            color: Color(0xFFF3EDE1),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 19, color: _gold),
        ),
        Expanded(
          child: isGenre
              ? DropdownButtonFormField<String>(
                  initialValue: _bookGenre,
                  decoration: _bookFieldDecoration(label, hint),
                  icon: const Icon(Icons.keyboard_arrow_down, color: _ink),
                  items:
                      const [
                            'Fantasy',
                            'Fiction',
                            'Mystery',
                            'Romance',
                            'Science Fiction',
                            'Non-fiction',
                          ]
                          .map(
                            (genre) => DropdownMenuItem(
                              value: genre,
                              child: Text(genre),
                            ),
                          )
                          .toList(),
                  onChanged: (value) => setState(() => _bookGenre = value),
                )
              : TextFormField(
                  controller: controller,
                  validator: validator,
                  keyboardType: keyboard,
                  maxLines: lines,
                  decoration: _bookFieldDecoration(label, hint),
                ),
        ),
      ],
    ),
  );

  InputDecoration _bookFieldDecoration(String label, String hint) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(
          color: _ink,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        hintStyle: const TextStyle(color: _muted, fontSize: 14),
        filled: true,
        fillColor: _card.withValues(alpha: .65),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 15,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _gold, width: 1.4),
        ),
      );

  Widget _buildHeader(bool compact) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          _CircleButton(
            tooltip: 'Back',
            icon: Icons.arrow_back_rounded,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          const Spacer(),
          _CircleButton(
            tooltip: 'Add book',
            icon: Icons.add_rounded,
            filled: true,
            onPressed: _addBook,
          ),
        ],
      ),
      SizedBox(height: compact ? 22 : 26),
      Text(
        'My Publishing',
        style: TextStyle(
          color: _ink,
          fontFamily: 'Georgia',
          fontSize: compact ? 34 : 40,
          fontWeight: FontWeight.w700,
          letterSpacing: -1.2,
        ),
      ),
    ],
  );

  Widget _buildCollectionHeader(bool compact) => Row(
    children: [
      Expanded(
        child: Text(
          'Published Books',
          style: TextStyle(
            color: _ink,
            fontFamily: 'Georgia',
            fontSize: compact ? 21 : 24,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      Text(
        '${_workspace.books.length} books',
        style: const TextStyle(color: _gold, fontSize: 16),
      ),
    ],
  );

  Widget _emptyBooks() => Container(
    height: 168,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: _card.withValues(alpha: .55),
      borderRadius: BorderRadius.circular(17),
      border: Border.all(color: _line),
    ),
    child: const Text(
      'Your published books will appear here.',
      style: TextStyle(color: _muted, fontSize: 15),
    ),
  );

  Widget _bookGrid(double maxWidth, bool compact) {
    final columns = maxWidth < 400 ? 2 : 3;
    return GridView.builder(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 16,
        mainAxisSpacing: 15,
        childAspectRatio: compact ? .56 : .61,
      ),
      itemCount: _workspace.books.length,
      itemBuilder: (context, index) {
        final book = _workspace.books[index];
        return _PublisherBookCard(
          book: book,
          onManage: () => _manageBook(book),
        );
      },
    );
  }

  Widget _buildAuthorsHeader(bool compact) => Row(
    children: [
      Expanded(
        child: Text(
          'Authors Worked With',
          style: TextStyle(
            color: _ink,
            fontFamily: 'Georgia',
            fontSize: compact ? 20 : 24,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      Text(
        '${_workspace.authors.length} '
        '${_workspace.authors.length == 1 ? 'author' : 'authors'}',
        style: const TextStyle(color: _gold, fontSize: 16),
      ),
    ],
  );

  Widget _authorGrid(double maxWidth, bool compact) {
    final columns = maxWidth < 400 ? 2 : 3;
    return GridView.builder(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 16,
        mainAxisSpacing: 15,
        childAspectRatio: compact ? .94 : 1,
      ),
      itemCount: _workspace.authors.length,
      itemBuilder: (context, index) {
        final author = _workspace.authors[index];
        final bookCount = _workspace.books
            .where(
              (book) =>
                  book.author.trim().toLowerCase() ==
                  author.name.trim().toLowerCase(),
            )
            .length;
        return _PublisherAuthorCard(
          author: author,
          bookCount: bookCount,
          onOpen: () => author.uid != null
              ? openProfileByUid(context, author.uid!)
              : _showAuthorProfile(author),
          onManage: () => _showAuthorProfile(author),
        );
      },
    );
  }

  Widget _emptyAuthors() => Container(
    height: 132,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: _card.withValues(alpha: .55),
      borderRadius: BorderRadius.circular(17),
      border: Border.all(color: _line),
    ),
    child: const Text(
      'Add authors you have worked with.',
      style: TextStyle(color: _muted, fontSize: 15),
    ),
  );

  Widget _addAction({required String label, required VoidCallback onPressed}) =>
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.add_circle_outline_rounded, size: 25),
          label: Text(label),
          style: TextButton.styleFrom(
            foregroundColor: _gold,
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
          ),
        ),
      );

  Future<void> _showAuthorProfile(PublisherAuthorRecord author) async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(author.name),
        content: Text(
          author.about.isEmpty ? 'No profile details added yet.' : author.about,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'close'),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'edit'),
            child: const Text('Edit profile'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text('Remove author'),
          ),
        ],
      ),
    );
    if (action == 'edit') await _editAuthor(author);
    if (action == 'delete' && mounted) {
      setState(
        () => _workspace.authors.removeWhere((item) => item.id == author.id),
      );
      await _persistPrivateWorkspace();
    }
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.filled = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      fixedSize: const Size(46, 46),
      backgroundColor: filled ? _gold : const Color(0xFFF6EBDD),
      foregroundColor: filled ? Colors.white : _ink,
    ),
    icon: Icon(icon, size: filled ? 29 : 22),
  );
}

class _PublisherAuthorCard extends StatelessWidget {
  const _PublisherAuthorCard({
    required this.author,
    required this.bookCount,
    required this.onOpen,
    required this.onManage,
  });

  final PublisherAuthorRecord author;
  final int bookCount;
  final VoidCallback onOpen;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) => Material(
    color: _card.withValues(alpha: .5),
    borderRadius: BorderRadius.circular(17),
    child: InkWell(
      onTap: onOpen,
      onLongPress: onManage,
      borderRadius: BorderRadius.circular(17),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: _line),
        ),
        child: Stack(children: [
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              tooltip: 'Edit or remove',
              visualDensity: VisualDensity.compact,
              onPressed: onManage,
              icon: const Icon(Icons.more_horiz, color: _muted, size: 20),
            ),
          ),
          Padding(
          padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Center(
                  child: Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFFAF1E6),
                      border: Border.all(color: _line.withValues(alpha: .8)),
                    ),
                    child: const Icon(
                      Icons.person_outline_rounded,
                      color: _gold,
                      size: 47,
                    ),
                  ),
                ),
              ),
              Text(
                author.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 7),
              Row(
                children: [
                  const Icon(Icons.menu_book_outlined, color: _muted, size: 18),
                  const SizedBox(width: 6),
                  Text(
                    '$bookCount ${bookCount == 1 ? 'book' : 'books'}',
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
                ],
              ),
              if (author.uid != null)
                const Padding(
                  padding: EdgeInsets.only(top: 3),
                  child: Text(
                    'On Novelly · tap to view',
                    style: TextStyle(color: _gold, fontSize: 11),
                  ),
                ),
            ],
          ),
        ),
        ]),
      ),
    ),
  );
}

class _PublisherBookCard extends StatelessWidget {
  const _PublisherBookCard({required this.book, required this.onManage});

  final PublisherBookRecord book;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Container(
      decoration: BoxDecoration(
        color: _card.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: _line.withValues(alpha: .9)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onManage,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: constraints.maxWidth * 1.01,
                child: Container(
                  color: const Color(0xFFFBF5EE).withValues(alpha: .75),
                  child: book.imageBytes == null && book.imagePath == null
                      ? const Center(
                          child: Icon(
                            Icons.menu_book_outlined,
                            color: _gold,
                            size: 64,
                          ),
                        )
                      : Image(
                          image: book.imageBytes != null
                              ? MemoryImage(book.imageBytes!)
                              : imageProviderForPath(book.imagePath!),
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) =>
                              const Center(
                                child: Icon(
                                  Icons.menu_book_outlined,
                                  color: _gold,
                                  size: 64,
                                ),
                              ),
                        ),
                ),
              ),
              Container(
                height: constraints.maxWidth * .62,
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: _line)),
                ),
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      book.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                    const Spacer(),
                    Text(
                      book.year,
                      style: const TextStyle(
                        color: _gold,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _PublisherAuthorDialog extends StatefulWidget {
  const _PublisherAuthorDialog({this.author});

  final PublisherAuthorRecord? author;

  @override
  State<_PublisherAuthorDialog> createState() => _PublisherAuthorDialogState();
}

class _PublisherAuthorDialogState extends State<_PublisherAuthorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.author?.name ?? '');
  late final _about = TextEditingController(text: widget.author?.about ?? '');

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.author == null ? 'Add author' : 'Edit author profile'),
    content: Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field(_name, 'Author name'),
          TextFormField(
            controller: _about,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Profile details'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (!_formKey.currentState!.validate()) return;
          Navigator.pop(
            context,
            PublisherAuthorRecord(
              id: widget.author?.id ?? '',
              name: _name.text.trim(),
              about: _about.text.trim(),
            ),
          );
        },
        child: const Text('Save'),
      ),
    ],
  );
}

class _AuthorPick {
  const _AuthorPick(this.name, [this.uid]);
  final String name;
  final String? uid;
}

/// Finds registered writers as you type (partial names match), with a
/// fallback to add a plain name for someone who isn't on Novelly yet.
class _PublisherAuthorSearchDialog extends StatefulWidget {
  const _PublisherAuthorSearchDialog({
    required this.search,
    required this.addedNames,
    required this.addedUids,
  });

  final AuthorSearch search;
  final Iterable<String> addedNames;
  final Iterable<String> addedUids;

  @override
  State<_PublisherAuthorSearchDialog> createState() =>
      _PublisherAuthorSearchDialogState();
}

class _PublisherAuthorSearchDialogState
    extends State<_PublisherAuthorSearchDialog> {
  final _search = TextEditingController();
  Timer? _debounce;
  int _requestId = 0;
  List<AuthorSuggestion> _matches = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _runSearch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _runSearch);
  }

  Future<void> _runSearch() async {
    final id = ++_requestId;
    final query = _search.text.trim();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final found = await widget.search(query);
      if (!mounted || id != _requestId) return;
      setState(() {
        _matches = found;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim();
    final addedNames = widget.addedNames
        .map((name) => name.trim().toLowerCase())
        .toSet();
    final addedUids = widget.addedUids.toSet();
    final canAddPlain = query.isNotEmpty &&
        !_matches.any((m) => m.name.toLowerCase() == query.toLowerCase()) &&
        !addedNames.contains(query.toLowerCase());

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 560),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFFFFFCF7),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE8CDA6)),
          ),
          padding: const EdgeInsets.fromLTRB(19, 12, 19, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Add author',
                      style: TextStyle(
                        color: _ink,
                        fontFamily: 'Georgia',
                        fontSize: 21,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: _gold, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _search,
                onChanged: _onChanged,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, color: _gold, size: 19),
                  hintText: 'Type part of a writer’s name',
                  hintStyle: const TextStyle(color: _muted, fontSize: 12),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(7),
                    borderSide: const BorderSide(color: Color(0xFFE8CDA6)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(7),
                    borderSide: const BorderSide(color: _gold),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              Flexible(
                child: ListView(
                        shrinkWrap: true,
                        children: [
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                'Could not search registered writers: $_error',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: _muted, fontSize: 12),
                              ),
                            ),
                          if (!_loading && _error == null && _matches.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                query.isEmpty
                                    ? 'No writers have registered yet.'
                                    : 'No registered writer matches “$query”.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          for (final match in _matches)
                            _matchTile(match, addedUids, addedNames),
                          if (canAddPlain)
                            ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.person_add_alt_1_outlined,
                                color: _muted,
                                size: 20,
                              ),
                              title: Text(
                                'Add “$query” without a profile',
                                style: const TextStyle(color: _ink, fontSize: 13),
                              ),
                              subtitle: const Text(
                                'Not on Novelly yet, so it won’t be clickable.',
                                style: TextStyle(fontSize: 11),
                              ),
                              onTap: () =>
                                  Navigator.of(context).pop(_AuthorPick(query)),
                            ),
                        ],
                      ),
              ),
              const Divider(height: 1, color: _line),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(foregroundColor: _ink),
                  child: const Text('Cancel'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _matchTile(
    AuthorSuggestion match,
    Set<String> addedUids,
    Set<String> addedNames,
  ) {
    final isAdded =
        addedUids.contains(match.uid) ||
        addedNames.contains(match.name.toLowerCase());
    final image = match.imageUrl;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 2),
      leading: CircleAvatar(
        radius: 17,
        backgroundColor: const Color(0xFFFAF1E6),
        backgroundImage: image == null || image.isEmpty
            ? null
            : imageProviderForPath(image),
        child: image == null || image.isEmpty
            ? const Icon(Icons.person_outline, color: _gold, size: 19)
            : null,
      ),
      title: Text(match.name, style: const TextStyle(color: _ink, fontSize: 14)),
      trailing: Icon(
        isAdded ? Icons.check : Icons.add,
        color: isAdded ? _muted : _gold,
      ),
      onTap: isAdded
          ? null
          : () => Navigator.of(context).pop(_AuthorPick(match.name, match.uid)),
    );
  }
}

Widget _field(TextEditingController controller, String label) => TextFormField(
  controller: controller,
  decoration: InputDecoration(labelText: label),
  validator: (value) =>
      value == null || value.trim().isEmpty ? 'Required' : null,
);
