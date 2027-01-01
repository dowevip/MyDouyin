import UIKit

/// Personal library screen unifying Continue Watching, Collections, Bookshelf & Audio Subscriptions,
/// and TVBox / OpenList / M3U source management.
@MainActor
final class LibraryViewController: UIViewController {

    enum LibraryTab: Int, CaseIterable {
        case history = 0
        case collections = 1
        case bookshelf = 2
        case sources = 3
        case downloads = 4

        var title: String {
            switch self {
            case .history: return "继续观看"
            case .collections: return "收藏追剧"
            case .bookshelf: return "书架订阅"
            case .sources: return "影视源"
            case .downloads: return "离线下载"
            }
        }
    }

    private enum LibrarySection {
        case history([MediaCard])
        case posterCollection(title: String, items: [MediaCard])
        case landscapeCollection(title: String, items: [MediaCard])
        case books(title: String, items: [MediaCard])
        case audio(title: String, items: [MediaCard])
        case sources([TvboxSourceItem])
        case addSourceAction
        /// A platform that could not fill its shelf (signed out, failed), or the loading note.
        case hints([LibraryHint])
        /// Download jobs of one phase; the header subtitle counts them (and their size once finished).
        case downloads(title: String, subtitle: String, items: [CoreDownloadItem])
        case downloadGroups([OfflineDownloadGroup])

        var itemCount: Int {
            switch self {
            case .history(let items): return items.count
            case .posterCollection(_, let items): return items.count
            case .landscapeCollection(_, let items): return items.count
            case .books(_, let items): return items.count
            case .audio(_, let items): return items.count
            case .sources(let items): return items.count
            case .addSourceAction: return 1
            case .hints(let hints): return hints.count
            case .downloads(_, _, let items): return items.count
            case .downloadGroups(let groups): return groups.count
            }
        }
    }

    private let store: AppStore
    private let router: AppRouting

    private var selectedTab: LibraryTab = .history
    private var sections: [LibrarySection] = []
    private var shelfResults: [ModeID: ShelfResult] = [:]
    private var loadingTabs: Set<LibraryTab> = []
    /// Typed in the search bar: the library shows what matches across its tabs instead of one tab.
    private var libraryQuery = ""
    private let searchController = UISearchController(searchResultsController: nil)

    private let segmentContainer = UIView()
    private let segmentControl = UISegmentedControl(items: LibraryTab.allCases.map(\.title))
    private let segmentHairline = UIView()
    private var collectionView: UICollectionView!
    private let emptyStateView = LibraryEmptyStateView()

    init(store: AppStore, router: AppRouting) {
        self.store = store
        self.router = router
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.canvas
        navigationItem.title = "片库"
        navigationItem.largeTitleDisplayMode = .never

        setupSegmentHeader()
        setupCollectionView()
        setupEmptyState()
        setupSearch()
        updateNavBarItems()
        rebuildSections()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLibraryDidChange),
            name: .myDouyinLibraryDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioDidChange),
            name: .myDouyinAudioDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleModeDidChange),
            name: .myDouyinModeDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAuthDidChange),
            name: .myDouyinAuthDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleHongguoDidSync),
            name: .myDouyinHongguoDidSync,
            object: store
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshSelectedTab()
    }

    // MARK: - Header & Collection View

    private func setupSegmentHeader() {
        segmentContainer.backgroundColor = Theme.canvas
        segmentContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(segmentContainer)

        segmentControl.selectedSegmentIndex = selectedTab.rawValue
        segmentControl.addTarget(self, action: #selector(handleSegmentChanged), for: .valueChanged)
        segmentControl.translatesAutoresizingMaskIntoConstraints = false
        segmentContainer.addSubview(segmentControl)

        segmentHairline.backgroundColor = Theme.hairline
        segmentHairline.translatesAutoresizingMaskIntoConstraints = false
        segmentContainer.addSubview(segmentHairline)

        let scale = max(traitCollection.displayScale, 2.0)

        NSLayoutConstraint.activate([
            segmentContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            segmentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            segmentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            segmentControl.topAnchor.constraint(equalTo: segmentContainer.topAnchor, constant: Theme.Space.sm),
            segmentControl.leadingAnchor.constraint(equalTo: segmentContainer.leadingAnchor, constant: Theme.Space.lg),
            segmentControl.trailingAnchor.constraint(equalTo: segmentContainer.trailingAnchor, constant: -Theme.Space.lg),
            segmentControl.bottomAnchor.constraint(equalTo: segmentContainer.bottomAnchor, constant: -Theme.Space.md),

            segmentHairline.leadingAnchor.constraint(equalTo: segmentContainer.leadingAnchor),
            segmentHairline.trailingAnchor.constraint(equalTo: segmentContainer.trailingAnchor),
            segmentHairline.bottomAnchor.constraint(equalTo: segmentContainer.bottomAnchor),
            segmentHairline.heightAnchor.constraint(equalToConstant: 1.0 / scale),
        ])
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self, self.sections.indices.contains(sectionIndex) else {
                return Self.fallbackLayout()
            }
            return self.makeLayout(for: self.sections[sectionIndex], environment: environment)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = Theme.canvas
        collectionView.keyboardDismissMode = .interactive
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self

        collectionView.register(ContinueWatchingCell.self, forCellWithReuseIdentifier: ContinueWatchingCell.reuseId)
        collectionView.register(DramaPosterCardCell.self, forCellWithReuseIdentifier: DramaPosterCardCell.reuseId)
        collectionView.register(LandscapeVideoCardCell.self, forCellWithReuseIdentifier: LandscapeVideoCardCell.reuseId)
        collectionView.register(BookListRowCell.self, forCellWithReuseIdentifier: BookListRowCell.reuseId)
        collectionView.register(AudioRowCell.self, forCellWithReuseIdentifier: AudioRowCell.reuseId)
        collectionView.register(LibrarySourceRowCell.self, forCellWithReuseIdentifier: LibrarySourceRowCell.reuseId)
        collectionView.register(AddSourceActionCell.self, forCellWithReuseIdentifier: AddSourceActionCell.reuseId)
        collectionView.register(LibraryHintCell.self, forCellWithReuseIdentifier: LibraryHintCell.reuseId)
        collectionView.register(DownloadRowCell.self, forCellWithReuseIdentifier: DownloadRowCell.reuseId)
        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        collectionView.register(
            ShelfSectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: ShelfSectionHeaderView.reuseId
        )

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: segmentContainer.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupSearch() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "搜索片库：片名、作者、主播"
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
    }

    private func setupEmptyState() {
        emptyStateView.isHidden = true
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyStateView)

        NSLayoutConstraint.activate([
            emptyStateView.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor, constant: -24),
            emptyStateView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStateView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
    }

    private func updateNavBarItems() {
        if selectedTab == .sources {
            let addItem = UIBarButtonItem(
                image: UIImage(systemName: "plus"),
                style: .plain,
                target: self,
                action: #selector(didTapAddSource)
            )
            addItem.accessibilityLabel = "添加订阅或网盘"
            navigationItem.rightBarButtonItem = addItem
        } else if selectedTab == .downloads {
            navigationItem.rightBarButtonItem = UIBarButtonItem(title: "批量", style: .plain, target: self, action: #selector(openDownloadManager))
        } else {
            navigationItem.rightBarButtonItem = nil
        }
    }

    // MARK: - Layout

    private func makeLayout(
        for section: LibrarySection,
        environment: any NSCollectionLayoutEnvironment
    ) -> NSCollectionLayoutSection {
        let width = environment.container.effectiveContentSize.width
        let inset = Theme.Space.lg

        switch section {
        case .history:
            let columns = width >= 680 ? 2 : 1
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(102)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(102))
            let group = NSCollectionLayoutGroup.horizontalCompat(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = 10
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.md, leading: inset, bottom: Theme.Space.xxl, trailing: inset)
            return layoutSection

        case .posterCollection:
            let columns = width >= 960 ? 5 : (width >= 600 ? 4 : 3)
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(216)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(216))
            let group = NSCollectionLayoutGroup.horizontalCompat(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(10)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = Theme.Space.lg
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .landscapeCollection:
            let columns = width >= 960 ? 3 : 2
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(180)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(180))
            let group = NSCollectionLayoutGroup.horizontalCompat(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = Theme.Space.lg
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .books:
            let columns = width >= 760 ? 2 : 1
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(122)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(122))
            let group = NSCollectionLayoutGroup.horizontalCompat(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = Theme.Space.md
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .audio:
            let columns = width >= 760 ? 2 : 1
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(90)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(90))
            let group = NSCollectionLayoutGroup.horizontalCompat(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = 10
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xxl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .downloads, .downloadGroups:
            let columns = width >= 680 ? 2 : 1
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(92)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(92))
            let group = NSCollectionLayoutGroup.horizontalCompat(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)
            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = 10
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .sources:
            let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(74))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = 10
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.md, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .hints:
            let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(64))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])
            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = 10
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xxl, trailing: inset)
            return layoutSection

        case .addSourceAction:
            let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(52))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])
            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.xs, leading: inset, bottom: Theme.Space.xxl, trailing: inset)
            return layoutSection
        }
    }

    private func makeHeaderItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(36))
        return NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: size,
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
    }

    private static func fallbackLayout() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(60))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        return NSCollectionLayoutSection(group: group)
    }

    // MARK: - Section Data

    /// One platform shelf a library tab gathers from the core's `mine`-style channels.
    struct RemoteShelf: Equatable {
        enum Style { case poster, landscape, books, audio }
        let mode: ModeID
        let channelId: String
        let title: String
        let style: Style
        /// The channel's shelves this one takes, all when nil: a `mine` page also lists what was watched,
        /// which was not collected (#1366).
        var shelfIds: Set<String>?

        func cards(in snapshot: FeedSnapshot) -> [MediaCard] {
            let shelves = snapshot.shelves.filter { shelfIds?.contains($0.id) ?? true }
            var seen = Set<String>()
            return (snapshot.gridItems + shelves.flatMap(\.items)).filter { seen.insert($0.id).inserted }
        }
    }

    /// A plugin's own shelf: the first of these channels it has.
    static let pluginShelfChannels = ["shelf", "mine", "track"]

    /// The tab's built-in shelves, then each installed plugin's own shelf channel: a reader, comic or audio
    /// plugin's under 书架订阅, any other's under 收藏追剧.
    static func remoteShelves(for tab: LibraryTab, plugins: [ModeID], channels: (ModeID) -> [ChannelTab]) -> [RemoteShelf] {
        var shelves = builtinShelves[tab] ?? []
        for mode in plugins {
            let wantsBookshelf = mode.isReaderMode || mode.isAudioMode || mode.isComicMode
            let tabs = channels(mode)
            guard tab == (wantsBookshelf ? .bookshelf : .collections),
                  let channel = pluginShelfChannels.compactMap({ id in tabs.first { $0.id == id } }).first
            else { continue }
            let style: RemoteShelf.Style = mode.isReaderMode ? .books : mode.isAudioMode ? .audio : .poster
            shelves.append(RemoteShelf(mode: mode, channelId: channel.id, title: "\(mode.label) · \(channel.title)", style: style))
        }
        return shelves
    }

    private func remoteShelves(for tab: LibraryTab) -> [RemoteShelf] {
        Self.remoteShelves(for: tab, plugins: ModeRegistry.shared.installedPlugins ?? [], channels: store.channels(for:))
    }

    private static let builtinShelves: [LibraryTab: [RemoteShelf]] = [
        .collections: [
            RemoteShelf(mode: .hongguo, channelId: "track", title: "红果 · 我的追剧", style: .poster),
            RemoteShelf(mode: .bili, channelId: "mine", title: "B 站 · 我的收藏", style: .landscape, shelfIds: ["fav", "collections"]),
            RemoteShelf(mode: .renren, channelId: "mine", title: "人人视频 · 追剧", style: .poster, shelfIds: ["favorites"]),
        ],
        .bookshelf: [
            RemoteShelf(mode: .fanqie, channelId: "shelf", title: "番茄小说 · 云书架", style: .books),
            RemoteShelf(mode: .ximalaya, channelId: "mine", title: "喜马拉雅 · 订阅", style: .audio, shelfIds: ["subs"]),
        ],
    ]

    private struct ShelfResult {
        var items: [MediaCard] = []
        var hint: LibraryHint?
    }

    private func rebuildSections() {
        segmentControl.isEnabled = libraryQuery.isEmpty
        guard libraryQuery.isEmpty else {
            sections = searchSections(matching: libraryQuery)
            collectionView.reloadData()
            updateEmptyState()
            return
        }
        var built: [LibrarySection] = []

        switch selectedTab {
        case .history:
            if !store.watchHistory.isEmpty {
                built.append(.history(store.watchHistory))
            }

        case .collections, .bookshelf:
            var hints: [LibraryHint] = []
            for shelf in remoteShelves(for: selectedTab) {
                guard let result = shelfResults[shelf.mode] else { continue }
                if let hint = result.hint {
                    hints.append(hint)
                }
                guard !result.items.isEmpty else { continue }
                switch shelf.style {
                case .poster: built.append(.posterCollection(title: shelf.title, items: result.items))
                case .landscape: built.append(.landscapeCollection(title: shelf.title, items: result.items))
                case .books: built.append(.books(title: shelf.title, items: result.items))
                case .audio: built.append(.audio(title: shelf.title, items: result.items))
                }
            }
            if selectedTab == .collections, !localBookmarks.isEmpty {
                built.append(.posterCollection(title: "本地收藏", items: localBookmarks))
            }
            if loadingTabs.contains(selectedTab) {
                built.append(.hints([LibraryHint(mode: nil, message: "正在同步各平台的收藏…", action: .none)]))
            } else if !hints.isEmpty {
                built.append(.hints(hints))
            }

        case .sources:
            built.append(.sources(store.tvboxSources))
            built.append(.addSourceAction)

        case .downloads:
            let groups = OfflineDownloadGroup.groups(store.downloads)
            if !groups.isEmpty { built.append(.downloadGroups(groups)) }

        }

        sections = built
        collectionView.reloadData()
        updateEmptyState()
    }

    /// Those of the sites that keep no shelf of their own (#1586), but of a removed plugin nothing opens.
    private var localBookmarks: [MediaCard] {
        store.bookmarks.filter { !$0.source.siteCollects && store.isInstalled($0.source) }
    }

    /// What matches `query` in history, every platform shelf and the downloads, each under its own heading.
    private func searchSections(matching query: String) -> [LibrarySection] {
        func matches(_ fields: String...) -> Bool {
            fields.contains { $0.localizedStandardContains(query) }
        }
        func matching(_ cards: [MediaCard]) -> [MediaCard] {
            cards.filter { matches($0.title, $0.subtitle, $0.author) }
        }
        var built: [LibrarySection] = []
        let history = matching(store.watchHistory)
        if !history.isEmpty { built.append(.history(history)) }
        for tab in [LibraryTab.collections, .bookshelf] {
            for shelf in remoteShelves(for: tab) {
                let items = matching(shelfResults[shelf.mode]?.items ?? [])
                guard !items.isEmpty else { continue }
                switch shelf.style {
                case .poster: built.append(.posterCollection(title: shelf.title, items: items))
                case .landscape: built.append(.landscapeCollection(title: shelf.title, items: items))
                case .books: built.append(.books(title: shelf.title, items: items))
                case .audio: built.append(.audio(title: shelf.title, items: items))
                }
            }
        }
        let bookmarks = matching(localBookmarks)
        if !bookmarks.isEmpty { built.append(.posterCollection(title: "本地收藏", items: bookmarks)) }
        let downloads = store.downloads.filter { matches($0.title, $0.subtitle, $0.author) }
        if !downloads.isEmpty {
            built.append(.downloads(title: "离线下载", subtitle: "\(downloads.count) 个", items: downloads))
        }
        if !loadingTabs.isEmpty {
            built.append(.hints([LibraryHint(mode: nil, message: "正在同步各平台的收藏，结果还会增加…", action: .none)]))
        }
        return built
    }

    /// Fetches the tab's platform shelves in parallel; a signed-out or failing platform leaves a hint instead.
    private func loadRemoteShelves(for tab: LibraryTab) {
        guard !loadingTabs.contains(tab) else { return }
        loadingTabs.insert(tab)
        rebuildSections()
        Task { [weak self] in
            guard let self else { return }
            // A plugin's shelf channel is only known once its channels are.
            for mode in ModeRegistry.shared.installedPlugins ?? [] where self.store.channels(for: mode).isEmpty {
                _ = try? await self.store.loadChannels(for: mode)
            }
            let shelves = self.remoteShelves(for: tab)
            let results = await withTaskGroup(of: (ModeID, ShelfResult).self) { group in
                for shelf in shelves {
                    group.addTask { [store] in
                        await (shelf.mode, Self.fetch(shelf, store: store))
                    }
                }
                var collected: [ModeID: ShelfResult] = [:]
                for await (mode, result) in group {
                    collected[mode] = result
                }
                return collected
            }
            self.shelfResults.merge(results) { _, new in new }
            self.loadingTabs.remove(tab)
            self.collectionView.refreshControl?.endRefreshing()
            self.rebuildSections()
        }
    }

    private static func fetch(_ shelf: RemoteShelf, store: AppStore) async -> ShelfResult {
        do {
            let page = try await store.media().feed(mode: shelf.mode, channelId: shelf.channelId, cursor: "", filter: [:])
            return ShelfResult(items: shelf.cards(in: page.snapshot))
        } catch {
            if case .server(_, let detail)? = error as? CoreClientError, detail.action == .login {
                return ShelfResult(hint: LibraryHint(mode: shelf.mode, message: "\(shelf.mode.label) 未登录，登录后显示\(shelf.title.components(separatedBy: " · ").last ?? "收藏")", action: .login))
            }
            return ShelfResult(hint: LibraryHint(mode: shelf.mode, message: "\(shelf.mode.label)：\(error.localizedDescription)", action: .retry))
        }
    }

    private func updateEmptyState() {
        let isEmpty = sections.isEmpty
        emptyStateView.isHidden = !isEmpty
        guard isEmpty else { return }

        guard libraryQuery.isEmpty else {
            emptyStateView.configure(
                symbol: "magnifyingglass",
                title: "片库里没有「\(libraryQuery)」",
                subtitle: "搜的是继续观看、收藏追剧、书架订阅和离线下载；想找新内容请用「搜索」页"
            )
            return
        }

        switch selectedTab {
        case .history:
            emptyStateView.configure(
                symbol: "clock.arrow.circlepath",
                title: "暂无观看记录",
                subtitle: "在发现页播放视频、阅读小说或听书后，进度会自动同步到这里"
            )
        case .collections:
            emptyStateView.configure(
                symbol: "bookmark",
                title: "暂无收藏追剧",
                subtitle: "在红果、B 站、人人视频里追剧或收藏后，会集中显示在这里"
            )
        case .bookshelf:
            emptyStateView.configure(
                symbol: "books.vertical",
                title: "书架与订阅为空",
                subtitle: "在番茄小说、微信读书等阅读插件加入书架，或在喜马拉雅订阅节目后，会显示在这里"
            )
        case .sources:
            emptyStateView.configure(
                symbol: "tv.and.mediabox",
                title: "暂无影视源",
                subtitle: "点按下方按钮添加 TVBox 订阅、OpenList 网盘或 M3U 直播源"
            )
        case .downloads:
            emptyStateView.configure(
                symbol: "arrow.down.circle",
                title: "暂无离线下载",
                subtitle: "在详情页、播放器或短视频的「下载」里加入，下载完成后没有网络也能在这里播放"
            )
        }
    }

    // MARK: - Actions & Observers

    @objc private func handleSegmentChanged() {
        guard let tab = LibraryTab(rawValue: segmentControl.selectedSegmentIndex) else { return }
        selectedTab = tab
        updateNavBarItems()
        refreshSelectedTab()
        rebuildSections()
    }

    /// Refetches what the selected tab shows from the core.
    private func refreshSelectedTab() {
        switch selectedTab {
        case .history:
            Task { [weak self] in
                await self?.store.refreshHistory()
                self?.collectionView.refreshControl?.endRefreshing()
            }
        case .collections, .bookshelf:
            loadRemoteShelves(for: selectedTab)
            Task { [weak self] in await self?.store.refreshBookmarks() }
        case .sources:
            Task { [weak self] in
                await self?.store.refreshTvboxSources()
                self?.collectionView.refreshControl?.endRefreshing()
            }
        case .downloads:
            Task { [weak self] in
                await self?.store.refreshDownloads()
                self?.collectionView.refreshControl?.endRefreshing()
            }
        }
    }

    // MARK: - Downloads
    @objc private func openDownloadManager() { showDownloadManager(nil, selecting: true) }

    private func showDownloadManager(_ group: OfflineDownloadGroup?, selecting: Bool = false) {
        let controller = OfflineDownloadManagerController(store: store, router: router, group: group, selecting: selecting)
        present(UINavigationController(rootViewController: controller), animated: true)
    }


    private func performDownloadAction(_ action: DownloadRowCell.Action, item: CoreDownloadItem, from source: UIView) {
        switch action {
        case .cancel:
            runDownloadAction("已取消下载") { try await $0.cancelDownload(jobId: item.jobId) }
        case .retry:
            runDownloadAction("已重新开始下载") { try await $0.retryDownload(jobId: item.jobId) }
        case .share:
            guard let file = item.localFile() else {
                ToastPresenter.show("文件已不在本机", in: self)
                return
            }
            let activity = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            activity.popoverPresentationController?.sourceView = source
            activity.popoverPresentationController?.sourceRect = source.bounds
            present(activity, animated: true)
        case .delete:
            let alert = UIAlertController(
                title: "删除「\(item.title)」？",
                message: item.phase == .completed ? "下载的文件会从本机删除" : nil,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
                self?.runDownloadAction("已删除") { try await $0.deleteDownload(jobId: item.jobId) }
            })
            present(alert, animated: true)
        }
    }

    private func runDownloadAction(_ done: String, _ action: @escaping (AppStore) async throws -> Void) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await action(self.store)
                ToastPresenter.show(done, in: self)
            } catch {
                ToastPresenter.show("操作失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    @objc private func handlePullToRefresh() {
        refreshSelectedTab()
    }

    /// The kind first, then its fields: a TVBox subscription, a WebDAV or OpenList drive, or an M3U live source.
    @objc private func didTapAddSource() {
        let sheet = UIAlertController(title: "添加影视源", message: nil, preferredStyle: .actionSheet)
        let kinds: [(title: String, input: CoreTvboxSourceInput)] = [
            ("TVBox 订阅", CoreTvboxSourceInput(kind: "sub", url: "")),
            ("WebDAV 网盘", CoreTvboxSourceInput(kind: "disk", url: "", type: "webdav")),
            ("OpenList 网盘", CoreTvboxSourceInput(kind: "disk", url: "", type: "openlist")),
            ("M3U / TXT 直播源", CoreTvboxSourceInput(kind: "live", url: "")),
        ]
        for kind in kinds {
            sheet.addAction(UIAlertAction(title: kind.title, style: .default) { [weak self] _ in
                self?.presentSourceForm(title: kind.title, template: kind.input)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.barButtonItem = navigationItem.rightBarButtonItem
            if popover.barButtonItem == nil {
                popover.sourceView = view
                popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            }
        }
        present(sheet, animated: true)
    }

    private func presentSourceForm(title: String, template: CoreTvboxSourceInput) {
        let alert = UIAlertController(title: "添加\(title)", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "名称（可留空）" }
        alert.addTextField { field in
            field.placeholder = "地址 URL（https:// 或 http://）"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        let isWebDAV = template.type == "webdav"
        let isOpenList = template.type == "openlist"
        if isWebDAV {
            alert.addTextField { field in
                field.placeholder = "用户名"
                field.autocapitalizationType = .none
            }
            alert.addTextField { field in
                field.placeholder = "密码"
                field.isSecureTextEntry = true
            }
        } else if isOpenList {
            alert.addTextField { field in
                field.placeholder = "令牌 Token（可留空）"
                field.autocapitalizationType = .none
            }
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "添加", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let fields = (alert?.textFields ?? []).map { ($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            guard fields.count >= 2, !fields[1].isEmpty else {
                ToastPresenter.show("请输入有效的地址", in: self)
                return
            }
            var input = template
            input.name = fields[0]
            input.url = fields[1]
            if isWebDAV, fields.count >= 4 {
                input.username = fields[2]
                input.password = fields[3]
            } else if isOpenList, fields.count >= 3 {
                input.token = fields[2]
            }
            self.addSource(input)
        })
        present(alert, animated: true)
    }

    /// POST /api/v1/tvbox/sources.
    private func addSource(_ input: CoreTvboxSourceInput) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let added = try await self.store.client().addTvboxSource(input)
                await self.store.refreshTvboxSources()
                ToastPresenter.show("已添加「\(added.name.isEmpty ? input.url : added.name)」", in: self)
            } catch {
                ToastPresenter.show("添加失败：\(error.localizedDescription)", in: self)
            }
        }
    }

    /// A subscription becomes MyTV's active one (POST /api/v1/tvbox/sources/{id}/activate).
    private func activateSource(_ item: TvboxSourceItem) {
        guard Self.wireKind(of: item) == "sub" else {
            ToastPresenter.show("「\(item.name)」在 MyTV 的网盘或直播频道里浏览", in: self)
            return
        }
        guard !item.active else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.store.client().activateTvboxSource(id: item.id)
                await self.store.refreshTvboxSources()
                ToastPresenter.show("已启用「\(item.name)」", in: self)
            } catch {
                ToastPresenter.show("启用失败：\(error.localizedDescription)", in: self)
            }
        }
    }

    /// DELETE /api/v1/tvbox/sources/{id}?kind=…
    private func deleteSource(_ item: TvboxSourceItem) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.store.client().deleteTvboxSource(id: item.id, kind: Self.wireKind(of: item))
                await self.store.refreshTvboxSources()
                ToastPresenter.show("已删除「\(item.name)」", in: self)
            } catch {
                ToastPresenter.show("删除失败：\(error.localizedDescription)", in: self)
            }
        }
    }

    /// The core's source kind behind `CoreMediaRepository.tvboxSources`' labels.
    private static func wireKind(of item: TvboxSourceItem) -> String {
        if item.kindLabel == "订阅源" { return "sub" }
        if item.kindLabel.hasPrefix("网盘") { return "disk" }
        return "live"
    }

    private func performHintAction(_ hint: LibraryHint) {
        switch hint.action {
        case .login:
            router.openAccounts(highlighting: hint.mode, from: self)
        case .retry:
            refreshSelectedTab()
        default:
            break
        }
    }

    /// Un-collects in the platform account, then drops the card from the shelf it came from.
    private func uncollect(_ card: MediaCard) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.store.setCollectedRemotely(false, card: card)
                if card.source == .hongguo {
                    self.loadRemoteShelves(for: .collections)
                } else {
                    self.shelfResults[card.source]?.items.removeAll { $0.id == card.id }
                    self.rebuildSections()
                }
                ToastPresenter.show("已取消收藏「\(card.title)」", in: self)
            } catch {
                ToastPresenter.show("取消收藏失败：\(error.localizedDescription)", in: self)
            }
        }
    }

    private func uncollectAllSeasons(_ card: MediaCard, seasons: [HongguoSeasonGrouper.TrackedSeason]) {
        Task { [weak self] in
            guard let self else { return }
            let targets = seasons.filter { !$0.isResume }
            var failed = 0
            for s in (targets.isEmpty ? seasons : targets) {
                do { try await self.store.setCollectedRemotely(false, card: HongguoSeasonGrouper.card(from: card, season: s)) }
                catch { failed += 1 }
            }
            self.loadRemoteShelves(for: .collections)
            ToastPresenter.show(failed == 0 ? "已取消「\(card.title)」全部追剧" : "部分季取消失败，请刷新重试", in: self)
        }
    }

    @objc private func handleLibraryDidChange() {
        rebuildSections()
    }

    @objc private func handleHongguoDidSync() {
        if selectedTab == .collections { loadRemoteShelves(for: .collections) }
    }

    @objc private func handleAudioDidChange() {
        if selectedTab == .bookshelf || selectedTab == .collections {
            collectionView.reloadData()
        }
    }

    @objc private func handleModeDidChange() {
        if selectedTab == .sources {
            collectionView.reloadData()
        }
    }

    @objc private func handleAuthDidChange() {
        shelfResults.removeAll()
        if selectedTab == .collections || selectedTab == .bookshelf {
            loadRemoteShelves(for: selectedTab)
        }
    }

    private func handleAudioPlayAction(for card: MediaCard) {
        if store.activeAudio?.card.id == card.id {
            store.toggleAudioPlayPause()
        } else {
            store.startAudio(from: card)
            ToastPresenter.show("正在播放《\(card.title)》", in: self)
        }
    }
}

// MARK: - UICollectionViewDataSource & Delegate

extension LibraryViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].itemCount
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let section = sections[indexPath.section]

        switch section {
        case .history(let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ContinueWatchingCell.reuseId,
                for: indexPath
            ) as? ContinueWatchingCell else { return UICollectionViewCell() }
            cell.configure(with: items[indexPath.item])
            return cell

        case .posterCollection(_, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: DramaPosterCardCell.reuseId,
                for: indexPath
            ) as? DramaPosterCardCell else { return UICollectionViewCell() }
            let card = items[indexPath.item]
            cell.configure(with: card, aspectOverride: card.source == .hongguo ? .portrait : .poster)
            return cell

        case .landscapeCollection(_, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: LandscapeVideoCardCell.reuseId,
                for: indexPath
            ) as? LandscapeVideoCardCell else { return UICollectionViewCell() }
            cell.configure(with: items[indexPath.item], showModeBadge: true)
            return cell

        case .books(_, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: BookListRowCell.reuseId,
                for: indexPath
            ) as? BookListRowCell else { return UICollectionViewCell() }
            cell.configure(with: items[indexPath.item])
            return cell

        case .audio(_, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: AudioRowCell.reuseId,
                for: indexPath
            ) as? AudioRowCell else { return UICollectionViewCell() }
            let card = items[indexPath.item]
            let isPlaying = store.activeAudio?.card.id == card.id && store.activeAudio?.isPlaying == true
            cell.configure(with: card, isPlaying: isPlaying) { [weak self] in
                self?.handleAudioPlayAction(for: card)
            }
            return cell

        case .sources(let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: LibrarySourceRowCell.reuseId,
                for: indexPath
            ) as? LibrarySourceRowCell else { return UICollectionViewCell() }
            cell.configure(with: items[indexPath.item])
            return cell

        case .addSourceAction:
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: AddSourceActionCell.reuseId,
                for: indexPath
            ) as? AddSourceActionCell else { return UICollectionViewCell() }
            cell.configure(accent: Theme.accent(for: store.activeMode))
            return cell

        case .hints(let hints):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: LibraryHintCell.reuseId,
                for: indexPath
            ) as? LibraryHintCell else { return UICollectionViewCell() }
            cell.configure(hint: hints[indexPath.item], accent: Theme.accent(for: store.activeMode))
            return cell

        case .downloadGroups(let groups):
            guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DownloadRowCell.reuseId, for: indexPath) as? DownloadRowCell else { return UICollectionViewCell() }
            let group = groups[indexPath.item]
            guard let item = group.items.first else { return cell }
            if group.episodic {
                cell.configureGroup(group, card: store.coreRepository?.offlineCard(item))
            } else {
                cell.configure(item: item, card: store.coreRepository?.offlineCard(item)) { [weak self, weak cell] action in
                    guard let self, let cell else { return }
                    self.performDownloadAction(action, item: item, from: cell)
                }
            }
            return cell

        case .downloads(_, _, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: DownloadRowCell.reuseId,
                for: indexPath
            ) as? DownloadRowCell else { return UICollectionViewCell() }
            let item = items[indexPath.item]
            cell.configure(item: item, card: store.coreRepository?.offlineCard(item)) { [weak self, weak cell] action in
                guard let self, let cell else { return }
                self.performDownloadAction(action, item: item, from: cell)
            }
            return cell
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        guard kind == UICollectionView.elementKindSectionHeader,
              let header = collectionView.dequeueReusableSupplementaryView(
                  ofKind: kind,
                  withReuseIdentifier: ShelfSectionHeaderView.reuseId,
                  for: indexPath
              ) as? ShelfSectionHeaderView,
              sections.indices.contains(indexPath.section) else {
            return UICollectionReusableView()
        }

        switch sections[indexPath.section] {
        case .posterCollection(let title, let items) where items.first?.source == .hongguo:
            header.configure(title: title, actionTitle: "检查更新") { [weak self] in
                guard let self else { return }
                self.checkHongguoUpdates(store: self.store)
            }
        case .posterCollection(let title, _),
             .landscapeCollection(let title, _),
             .books(let title, _),
             .audio(let title, _):
            header.configure(title: title)
        case .sources(let items):
            let activeCount = items.filter(\.active).count
            header.configure(
                title: "TVBox · 网盘 · 直播源",
                subtitle: "\(activeCount)/\(items.count) 已启用",
                actionTitle: "+ 添加订阅/网盘",
                accent: Theme.accent(for: store.activeMode)
            ) { [weak self] in
                self?.didTapAddSource()
            }
        case .downloadGroups(let groups):
            header.configure(title: "离线下载", subtitle: "\(groups.count) 项", actionTitle: "批量管理") { [weak self] in self?.openDownloadManager() }
        case .downloads(let title, let subtitle, _):
            header.configure(title: title, subtitle: subtitle)
        default:
            break
        }
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard sections.indices.contains(indexPath.section) else { return }

        switch sections[indexPath.section] {
        case .history(let items):
            guard items.indices.contains(indexPath.item) else { return }
            router.openCard(items[indexPath.item], playlist: items, from: self)

        case .posterCollection(_, let items),
             .landscapeCollection(_, let items),
             .books(_, let items),
             .audio(_, let items):
            guard items.indices.contains(indexPath.item) else { return }
            router.openCard(items[indexPath.item], playlist: items, from: self)

        case .sources(let items):
            guard items.indices.contains(indexPath.item) else { return }
            activateSource(items[indexPath.item])

        case .addSourceAction:
            didTapAddSource()

        case .hints(let hints):
            guard hints.indices.contains(indexPath.item) else { return }
            performHintAction(hints[indexPath.item])

        case .downloadGroups(let groups):
            guard groups.indices.contains(indexPath.item), let item = groups[indexPath.item].items.first else { return }
            let group = groups[indexPath.item]
            if group.episodic { showDownloadManager(group) }
            else if item.phase == .completed { router.openOfflineDownload(item, from: self) }
        case .downloads(_, _, let items):
            guard items.indices.contains(indexPath.item), items[indexPath.item].phase == .completed else { return }
            router.openOfflineDownload(items[indexPath.item], from: self)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard sections.indices.contains(indexPath.section) else { return nil }

        switch sections[indexPath.section] {
        case .history(let items):
            guard items.indices.contains(indexPath.item) else { return nil }
            let card = items[indexPath.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                let collected = self.store.isCollected(card)

                let openAction = UIAction(title: "查看详情", image: UIImage(systemName: "info.circle")) { [weak self] _ in
                    guard let self else { return }
                    self.router.openDetail(for: card, from: self)
                }
                let isBookshelf = card.source.isReaderMode || card.source.isComicMode
                let collectAction = UIAction(
                    title: collected ? (isBookshelf ? "移出书架" : "移出收藏") : (isBookshelf ? "加入书架" : "加入收藏"),
                    image: UIImage(systemName: collected ? "bookmark.slash" : "bookmark")
                ) { [weak self] _ in
                    Task { [weak self] in
                        do {
                            try await self?.store.setCollectedRemotely(!collected, card: card)
                            guard let self else { return }
                            let word = isBookshelf ? "书架" : "收藏"
                            ToastPresenter.show(collected ? "已移出\(word)" : "已加入\(word)「\(card.title)」", in: self)
                        } catch {
                            guard let self else { return }
                            ToastPresenter.show("操作失败：\(error.localizedDescription)", in: self)
                        }
                    }
                }
                let deleteAction = UIAction(
                    title: "删除观看记录",
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { [weak self] _ in
                    guard let self else { return }
                    self.store.removeHistory(card)
                    ToastPresenter.show("已移除「\(card.title)」", in: self)
                }
                return UIMenu(title: card.title, children: [openAction, collectAction, deleteAction])
            }

        case .posterCollection(_, let items),
             .landscapeCollection(_, let items),
             .books(_, let items),
             .audio(_, let items):
            guard items.indices.contains(indexPath.item) else { return nil }
            let card = items[indexPath.item]
            let isInCollectionsTab = !libraryQuery.isEmpty || selectedTab == .collections || selectedTab == .bookshelf

            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                var actions: [UIMenuElement] = [
                    UIAction(title: "查看详情", image: UIImage(systemName: "info.circle")) { [weak self] _ in
                        guard let self else { return }
                        self.router.openDetail(for: card, from: self)
                    }
                ]
                let trackedSeasons = card.source == .hongguo ? HongguoSeasonGrouper.trackedSeasons(from: card) : []
                if trackedSeasons.count > 1 {
                    let seasonItems = trackedSeasons.map { s in
                        UIAction(title: s.episode > 0 ? "\(s.label) · 看到第\(s.episode)集" : s.label, image: UIImage(systemName: s.id == card.id ? "play.circle.fill" : "play.circle")) { [weak self] _ in
                            guard let self else { return }
                            let target = HongguoSeasonGrouper.card(from: card, season: s)
                            self.router.openDramaBinge(card: target, detail: nil, episodeIndex: target.startEpisodeIndex, from: self)
                        }
                    }
                    actions.append(UIMenu(title: "切换季（共 \(trackedSeasons.count) 季）", image: UIImage(systemName: "rectangle.stack"), children: seasonItems))
                }
                if card.source.isReaderMode {
                    actions.append(UIAction(title: "继续阅读", image: UIImage(systemName: "book")) { [weak self] _ in
                        guard let self else { return }
                        self.router.openNovelReader(book: card, chapterIndex: max(0, card.episode - 1), from: self)
                    })
                } else if card.source.isComicMode {
                    actions.append(UIAction(title: "继续阅读", image: UIImage(systemName: "book")) { [weak self] _ in
                        guard let self else { return }
                        self.router.openComicReader(comic: card, chapterId: nil, detail: nil, from: self)
                    })
                }
                if isInCollectionsTab {
                    let isBookshelf = card.source.isReaderMode || card.source.isComicMode
                    let uncollectTitle = trackedSeasons.count > 1 ? "取消\(card.extra["trackedPrimarySeasonLabel"]?.stringValue ?? "当前季")收藏" : (isBookshelf ? "移出书架" : "取消收藏")
                    actions.append(UIAction(title: uncollectTitle, image: UIImage(systemName: "bookmark.slash"), attributes: .destructive) { [weak self] _ in
                        self?.uncollect(card)
                    })
                    if trackedSeasons.count > 1 {
                        actions.append(UIAction(title: "取消整剧收藏（共 \(trackedSeasons.count) 季）", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                            self?.uncollectAllSeasons(card, seasons: trackedSeasons)
                        })
                    }
                }
                return UIMenu(title: card.title, children: actions)
            }

        case .sources(let items):
            guard items.indices.contains(indexPath.item) else { return nil }
            let item = items[indexPath.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                UIMenu(title: item.name, children: [
                    UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                        self?.deleteSource(item)
                    },
                ])
            }

        case .downloadGroups(let groups):
            guard groups.indices.contains(indexPath.item) else { return nil }
            let group = groups[indexPath.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                UIMenu(title: group.title, children: [UIAction(title: "管理下载", image: UIImage(systemName: "checklist")) { [weak self] _ in self?.showDownloadManager(group, selecting: true) }])
            }
        case .downloads(_, _, let items):
            guard items.indices.contains(indexPath.item) else { return nil }
            let item = items[indexPath.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self, let cell = collectionView.cellForItem(at: indexPath) else { return nil }
                let actions = DownloadRowCell.actions(for: item).map { action in
                    UIAction(
                        title: action.title, image: UIImage(systemName: action.symbol),
                        attributes: action == .delete ? .destructive : []
                    ) { [weak self] _ in
                        self?.performDownloadAction(action, item: item, from: cell)
                    }
                }
                return UIMenu(title: item.title, children: actions)
            }

        case .addSourceAction, .hints:
            return nil
        }
    }
}

// MARK: - UICollectionViewDataSourcePrefetching

extension LibraryViewController: UICollectionViewDataSourcePrefetching {
    private func prefetchURLs(for indexPaths: [IndexPath]) -> [URL] {
        var urls: [URL] = []
        urls.reserveCapacity(indexPaths.count)
        for indexPath in indexPaths {
            guard sections.indices.contains(indexPath.section) else { continue }
            switch sections[indexPath.section] {
            case .history(let items),
                 .posterCollection(_, let items),
                 .landscapeCollection(_, let items),
                 .books(_, let items),
                 .audio(_, let items):
                guard items.indices.contains(indexPath.item) else { continue }
                let card = items[indexPath.item]
                if let cover = card.coverURL { urls.append(cover) }
                if let avatar = card.authorAvatarURL { urls.append(avatar) }

            case .downloadGroups(let groups):
                guard groups.indices.contains(indexPath.item), let item = groups[indexPath.item].items.first, let cover = store.coreRepository?.offlineCard(item).coverURL else { continue }
                urls.append(cover)
            case .downloads(_, _, let items):
                guard items.indices.contains(indexPath.item),
                      let cover = store.coreRepository?.offlineCard(items[indexPath.item]).coverURL else { continue }
                urls.append(cover)

            case .sources, .addSourceAction, .hints:
                break
            }
        }
        return urls
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let urls = prefetchURLs(for: indexPaths)
        guard !urls.isEmpty else { return }
        let scale = max(traitCollection.displayScale, 2.0)
        let targetPixelSize = CGSize(width: 240 * scale, height: 320 * scale)
        Task {
            await ImagePipeline.shared.prefetch(urls: urls, targetPixelSize: targetPixelSize)
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        let urls = prefetchURLs(for: indexPaths)
        guard !urls.isEmpty else { return }
        Task {
            await ImagePipeline.shared.cancelPrefetch(urls: urls)
        }
    }
}

// MARK: - Download Row Cell

/// One download job: cover, title, progress or size, and the actions its phase allows.
@MainActor
private final class DownloadRowCell: UICollectionViewCell {
    static let reuseId = "DownloadRowCell"

    enum Action {
        case cancel, retry, share, delete

        var title: String {
            switch self {
            case .cancel: return "取消"
            case .retry: return "重试"
            case .share: return "导出"
            case .delete: return "删除"
            }
        }

        var symbol: String {
            switch self {
            case .cancel: return "xmark.circle"
            case .retry: return "arrow.clockwise"
            case .share: return "square.and.arrow.up"
            case .delete: return "trash"
            }
        }
    }

    /// Active jobs can be canceled; finished ones exported (a single file still on disk) or deleted;
    /// failed or canceled ones retried or deleted.
    static func actions(for item: CoreDownloadItem) -> [Action] {
        switch item.phase {
        case .active: return [.cancel]
        case .completed: return item.localFile() != nil ? [.share, .delete] : [.delete]
        case .failed: return [.retry, .delete]
        }
    }

    private let cardContainer = UIView()
    private let artworkView = MediaArtworkView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let buttonStack = UIStackView()
    private var onAction: ((Action) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        cardContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardContainer)
        cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
        observeUserInterfaceStyleChange { cell in
            cell.cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
        }

        artworkView.translatesAutoresizingMaskIntoConstraints = false
        artworkView.applyContinuousCorners(8)
        artworkView.clipsToBounds = true

        titleLabel.font = Theme.Font.cardTitleCompact()
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 2
        metaLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        metaLabel.textColor = Theme.textSecondary
        metaLabel.numberOfLines = 2
        progressView.trackTintColor = Theme.surfaceElevated

        buttonStack.axis = .horizontal
        buttonStack.spacing = 8

        let textStack = UIStackView(arrangedSubviews: [titleLabel, metaLabel, progressView, buttonStack])
        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 6
        textStack.setCustomSpacing(8, after: progressView)
        textStack.translatesAutoresizingMaskIntoConstraints = false

        cardContainer.addSubview(artworkView)
        cardContainer.addSubview(textStack)
        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkView.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 12),
            artworkView.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 12),
            artworkView.bottomAnchor.constraint(lessThanOrEqualTo: cardContainer.bottomAnchor, constant: -12),
            artworkView.widthAnchor.constraint(equalToConstant: 104),
            artworkView.heightAnchor.constraint(equalToConstant: 58),

            textStack.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),
            textStack.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 12),
            textStack.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -12),
            progressView.widthAnchor.constraint(equalTo: textStack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configureGroup(_ group: OfflineDownloadGroup, card: MediaCard?) {
        guard let item = group.items.first else { return }
        configure(item: item, card: card, onAction: { _ in })
        onAction = nil
        titleLabel.text = group.title
        metaLabel.text = group.summary + "  ›"
        metaLabel.textColor = Theme.textSecondary
        progressView.isHidden = true
        buttonStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttonStack.isHidden = true
        accessibilityLabel = group.title + "，" + group.summary
    }

    func configure(item: CoreDownloadItem, card: MediaCard?, onAction: @escaping (Action) -> Void) {
        buttonStack.isHidden = false
        accessibilityLabel = nil
        self.onAction = onAction
        artworkView.configure(
            mood: card?.artworkMood ?? .obsidianEmber,
            monogram: card?.artworkMonogram ?? "",
            topLeftText: item.isAudio ? "音频" : item.isComic ? "漫画" : nil,
            showBottomScrim: false,
            coverURL: card?.coverURL
        )
        titleLabel.text = item.title.isEmpty ? item.id : item.title

        let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        let episode = item.isComic ? item.subtitle : item.episodeIndex > 0 ? "第 \(item.episodeIndex + 1) 集" : ""
        progressView.isHidden = item.phase != .active
        switch item.phase {
        case .active:
            let fraction = Float(min(max(item.progress, 0), 1))
            progressView.progress = fraction
            progressView.progressTintColor = Theme.accent(for: item.source)
            let done = item.bytesTotal > 0 ? "\(size(item.bytesDone)) / \(size(item.bytesTotal))" : size(item.bytesDone)
            let state = item.status == "queued" ? "等待中" : "\(Int(fraction * 100))%"
            metaLabel.text = [state, done].joined(separator: " · ")
            metaLabel.textColor = Theme.textSecondary
        case .completed:
            let bytes = max(item.bytesTotal, item.bytesDone)
            metaLabel.text = [item.author, episode, bytes > 0 ? size(bytes) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
            metaLabel.textColor = Theme.textSecondary
        case .failed:
            let reason = item.status == "canceled" ? "已取消" : (item.error.isEmpty ? "下载失败" : "失败：\(item.error)")
            metaLabel.text = reason
            metaLabel.textColor = item.status == "canceled" ? Theme.textTertiary : Theme.danger
        }

        buttonStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for action in Self.actions(for: item) {
            var config = UIButton.Configuration.gray()
            config.cornerStyle = .capsule
            config.buttonSize = .mini
            config.image = UIImage(systemName: action.symbol)
            config.imagePadding = 4
            config.title = action.title
            config.baseForegroundColor = action == .delete ? Theme.danger : Theme.textPrimary
            let button = UIButton(configuration: config)
            button.addAction(UIAction { [weak self] _ in self?.onAction?(action) }, for: .touchUpInside)
            buttonStack.addArrangedSubview(button)
        }
    }
}

// MARK: - Offline series and batch management

@MainActor
private final class OfflineDownloadManagerController: UITableViewController {
    private let store: AppStore
    private let router: AppRouting
    private let groupScope: OfflineDownloadGroup?
    private var groups: [OfflineDownloadGroup] = []
    private var selecting: Bool
    private var selected = Set<String>()
    private var busy = false

    init(store: AppStore, router: AppRouting, group: OfflineDownloadGroup?, selecting: Bool) {
        self.store = store; self.router = router; self.groupScope = group; self.selecting = selecting
        super.init(style: .insetGrouped)
        title = group?.title ?? "批量管理"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = Theme.canvas
        tableView.allowsSelection = true
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: .myDouyinLibraryDidChange, object: store)
        refresh()
    }
    @objc private func close() { dismiss(animated: true) }
    @objc private func refresh() {
        groups = groupScope?.managerGroups(from: store.downloads) ?? OfflineDownloadGroup.groups(store.downloads)
        selected.formIntersection(Set(groups.flatMap(\.items).map(\.jobId)))
        tableView.reloadData()
        updateButtons()
    }
    private var jobs: [CoreDownloadItem] { groups.flatMap(\.items).filter { selected.contains($0.jobId) } }
    private func updateButtons() {
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: selecting ? "完成" : "多选", style: .plain, target: self, action: #selector(toggleSelect)),
        ] + (selecting ? [UIBarButtonItem(title: selected.count == groups.flatMap(\.items).count && !selected.isEmpty ? "取消全选" : "全选", style: .plain, target: self, action: #selector(toggleAllDownloads))] : [])
        let picked = jobs
        let active = picked.filter { $0.phase == .active }
        let failed = picked.filter { $0.phase == .failed }
        let deletable = picked.filter { $0.phase != .active }
        let exportable = picked.compactMap { $0.localFile() }
        let actions = [
            UIAction(title: "删除所选 (\(deletable.count))", image: UIImage(systemName: "trash"), attributes: deletable.isEmpty ? [.disabled, .destructive] : .destructive) { [weak self] _ in self?.confirmDelete(deletable) },
            UIAction(title: "取消下载 (\(active.count))", image: UIImage(systemName: "xmark.circle"), attributes: active.isEmpty ? .disabled : []) { [weak self] _ in self?.perform(active, action: .cancel) },
            UIAction(title: "重试所选 (\(failed.count))", image: UIImage(systemName: "arrow.clockwise"), attributes: failed.isEmpty ? .disabled : []) { [weak self] _ in self?.perform(failed, action: .retry) },
            UIAction(title: "导出所选 (\(exportable.count))", image: UIImage(systemName: "square.and.arrow.up"), attributes: exportable.isEmpty ? .disabled : []) { [weak self] _ in self?.export(exportable) }
        ]
        let total = picked.reduce(Int64(0)) { $0 + max(0, $1.bytesDone) }
        let count = UIBarButtonItem(title: "已选 \(picked.count) · \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))", style: .plain, target: nil, action: nil)
        count.isEnabled = false
        let menu = UIBarButtonItem(title: "操作", image: nil, primaryAction: nil, menu: UIMenu(children: actions))
        menu.isEnabled = !picked.isEmpty && !busy
        toolbarItems = [count, .flexibleSpace(), menu]
        navigationController?.setToolbarHidden(!selecting, animated: false)
    }
    @objc private func toggleSelect() { selecting.toggle(); selected.removeAll(); refresh() }
    @objc private func toggleAllDownloads() {
        let all = Set(groups.flatMap(\.items).map(\.jobId))
        selected = selected == all ? [] : all
        refresh()
    }
    override func numberOfSections(in tableView: UITableView) -> Int { groups.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { groups[section].items.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let g = groups[section]; return g.title + " · " + g.summary
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = groups[indexPath.section].items[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = groups[indexPath.section].episodic ? OfflineDownloadGroup.episodeTitle(item) : item.title
        cell.textLabel?.numberOfLines = 2
        let status: String
        switch item.phase {
        case .completed: status = "已下载"
        case .active: status = item.status == "queued" ? "等待中" : "下载中 \(Int(min(max(item.progress, 0), 1) * 100))%"
        case .failed: status = item.status == "canceled" ? "已取消" : "下载失败"
        }
        cell.detailTextLabel?.text = status + " · " + ByteCountFormatter.string(fromByteCount: max(0, item.bytesDone), countStyle: .file)
        cell.detailTextLabel?.textColor = Theme.textSecondary
        cell.accessoryType = selecting ? (selected.contains(item.jobId) ? .checkmark : .none) : (item.phase == .completed ? .disclosureIndicator : .none)
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !busy, groups.indices.contains(indexPath.section), groups[indexPath.section].items.indices.contains(indexPath.row) else { return }
        let item = groups[indexPath.section].items[indexPath.row]
        if selecting {
            if selected.contains(item.jobId) { selected.remove(item.jobId) } else { selected.insert(item.jobId) }
            tableView.reloadRows(at: [indexPath], with: .none); updateButtons()
        } else if item.phase == .completed {
            router.openOfflineDownload(item, from: self)
        } else {
            let alert = UIAlertController(title: item.title, message: nil, preferredStyle: .alert)
            if item.phase == .active { alert.addAction(UIAlertAction(title: "取消下载", style: .destructive) { [weak self] _ in self?.perform([item], action: .cancel) }) }
            else { alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in self?.perform([item], action: .retry) }); alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in self?.confirmDelete([item]) }) }
            alert.addAction(UIAlertAction(title: "关闭", style: .cancel)); present(alert, animated: true)
        }
    }
    private func confirmDelete(_ jobs: [CoreDownloadItem]) {
        let bytes = jobs.reduce(Int64(0)) { $0 + max(0, $1.bytesDone) }
        let alert = UIAlertController(title: "删除 \(jobs.count) 项下载？", message: "本机文件会被删除，预计释放 \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in self?.perform(jobs, action: .delete) })
        present(alert, animated: true)
    }
    private func perform(_ jobs: [CoreDownloadItem], action: DownloadRowCell.Action) {
        guard !busy, !jobs.isEmpty else { return }; busy = true; updateButtons()
        Task { [weak self] in
            guard let self else { return }
            var failures = 0, successes = 0
            for job in jobs {
                do {
                    guard let current = self.store.downloads.first(where: { $0.jobId == job.jobId }) else { continue }
                    switch action {
                    case .delete: guard current.phase != .active else { failures += 1; continue }; try await self.store.deleteDownload(jobId: job.jobId)
                    case .cancel: guard current.phase == .active else { failures += 1; continue }; try await self.store.cancelDownload(jobId: job.jobId)
                    case .retry: guard current.phase == .failed else { failures += 1; continue }; try await self.store.retryDownload(jobId: job.jobId)
                    case .share: continue
                    }
                    successes += 1; self.selected.remove(job.jobId)
                } catch { failures += 1 }
            }
            self.busy = false; self.refresh()
            ToastPresenter.show("\(action.title)成功 \(successes) 项" + (failures > 0 ? "，失败 \(failures) 项" : ""), in: self)
        }
    }
    private func export(_ urls: [URL]) {
        let share = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        share.popoverPresentationController?.sourceView = view
        share.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(share, animated: true)
    }
}

// MARK: - Continue Watching Wide Card Cell

@MainActor
private final class ContinueWatchingCell: UICollectionViewCell {
    static let reuseId = "ContinueWatchingCell"

    private let cardContainer = CardSurfaceView()
    private let artworkView = MediaArtworkView()
    private let modeIconView = UIImageView()
    private let titleLabel = UILabel()
    private let progressMetaLabel = UILabel()
    private let authorLabel = UILabel()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var progressFillWidth: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.backgroundColor = Theme.surface
        cardContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardContainer)

        artworkView.applyContinuousCorners(10)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(artworkView)

        modeIconView.contentMode = .scaleAspectFit
        modeIconView.applyContinuousCorners(5)
        modeIconView.clipsToBounds = true
        modeIconView.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(modeIconView)

        titleLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(titleLabel)

        progressMetaLabel.font = Theme.Font.tabularMeta(size: 11.5, weight: .medium)
        progressMetaLabel.textColor = Theme.textSecondary
        progressMetaLabel.numberOfLines = 1
        progressMetaLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(progressMetaLabel)

        authorLabel.font = Theme.Font.meta()
        authorLabel.textColor = Theme.textTertiary
        authorLabel.numberOfLines = 1
        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(authorLabel)

        progressTrack.backgroundColor = Theme.well
        progressTrack.applyContinuousCorners(1.5)
        progressTrack.clipsToBounds = true
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(progressTrack)

        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)

        let initialWidth = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: 0.05)
        progressFillWidth = initialWidth

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkView.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 10),
            artworkView.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 10),
            artworkView.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -10),
            artworkView.widthAnchor.constraint(equalToConstant: 128),
            artworkView.heightAnchor.constraint(equalToConstant: 78),

            modeIconView.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: 6),
            modeIconView.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 6),
            modeIconView.widthAnchor.constraint(equalToConstant: 20),
            modeIconView.heightAnchor.constraint(equalToConstant: 20),

            titleLabel.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: 1),
            titleLabel.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),

            progressMetaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            progressMetaLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),
            progressMetaLabel.bottomAnchor.constraint(equalTo: progressTrack.topAnchor, constant: -5),

            authorLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            authorLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            authorLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),

            progressTrack.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            progressTrack.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),
            progressTrack.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -1),
            progressTrack.heightAnchor.constraint(equalToConstant: 3),

            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            initialWidth,
        ])

        observeUserInterfaceStyleChange { cell in
            cell.cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
        }
        cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.cardContainer.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
            }
        }
    }

    func configure(with card: MediaCard) {
        let accent = Theme.accent(for: card.source)
        let frac = card.progressFraction

        let bottomBadge: String?
        if card.source.isReaderMode {
            bottomBadge = "第\(max(1, card.episode))章"
        } else {
            bottomBadge = card.formattedDuration.isEmpty ? nil : card.formattedDuration
        }

        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            bottomRightText: bottomBadge,
            progress: frac,
            progressAccent: accent,
            bookStyle: card.source.isReaderMode,
            coverURL: card.coverURL
        )
        ModeIcon.apply(card.source, to: modeIconView)
        titleLabel.text = card.title
        authorLabel.text = "\(card.source.label) · \(card.author)"

        let percent = Int((frac > 0 ? frac : 0.12) * 100)
        if card.source.isReaderMode {
            progressMetaLabel.text = "读至第 \(card.episode) 章 · \(percent)%"
        } else if card.source.isAudioMode {
            progressMetaLabel.text = "听到第 \(card.episode) 期 · \(percent)%"
        } else if card.totalEpisodes > 1 {
            progressMetaLabel.text = "看到第 \(card.episode)/\(card.totalEpisodes) 集 · \(percent)%"
        } else {
            progressMetaLabel.text = frac > 0 ? "已观看 \(percent)%" : "上次浏览"
        }

        progressFill.backgroundColor = accent
        progressFillWidth?.isActive = false
        progressFillWidth = progressFill.widthAnchor.constraint(
            equalTo: progressTrack.widthAnchor,
            multiplier: min(max(frac > 0 ? frac : 0.12, 0.06), 1.0)
        )
        progressFillWidth?.isActive = true
    }
}

// MARK: - Source Management Cells

@MainActor
private final class LibrarySourceRowCell: UICollectionViewCell {
    static let reuseId = "LibrarySourceRowCell"

    private let cardContainer = CardSurfaceView()
    private let iconContainer = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let kindBadge = PillBadgeView()
    private let urlLabel = UILabel()
    private let statusDot = UIView()
    private let statusLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.backgroundColor = Theme.surface
        cardContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardContainer)

        iconContainer.applyContinuousCorners(10)
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(iconContainer)

        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(iconView)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        kindBadge.setContentHuggingPriority(.required, for: .horizontal)
        kindBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleRow = UIStackView(arrangedSubviews: [titleLabel, kindBadge, UIView()])
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 6

        urlLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        urlLabel.textColor = Theme.textTertiary
        urlLabel.lineBreakMode = .byTruncatingMiddle

        let textStack = UIStackView(arrangedSubviews: [titleRow, urlLabel])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(textStack)

        statusDot.layer.cornerRadius = 4
        statusDot.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = Theme.Font.meta()
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let statusStack = UIStackView(arrangedSubviews: [statusDot, statusLabel])
        statusStack.axis = .horizontal
        statusStack.alignment = .center
        statusStack.spacing = 5
        statusStack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(statusStack)

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            iconContainer.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 12),
            iconContainer.centerYAnchor.constraint(equalTo: cardContainer.centerYAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 38),
            iconContainer.heightAnchor.constraint(equalToConstant: 38),

            iconView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),

            textStack.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 13),
            textStack.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -13),
            textStack.leadingAnchor.constraint(equalTo: iconContainer.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: statusStack.leadingAnchor, constant: -10),

            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8),

            statusStack.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -14),
            statusStack.centerYAnchor.constraint(equalTo: cardContainer.centerYAnchor),
        ])

        observeUserInterfaceStyleChange { cell in
            cell.cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
        }
        cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.cardContainer.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
            }
        }
    }

    func configure(with item: TvboxSourceItem) {
        let symbolName: String
        let iconTint: UIColor
        if item.kindLabel.contains("直播") || item.kindLabel.contains("M3U") {
            symbolName = "antenna.radiowaves.left.and.right"
            iconTint = Theme.accent(for: .live)
        } else if item.kindLabel.contains("网盘") || item.kindLabel.contains("WebDAV") {
            symbolName = "externaldrive.connected.to.line.below"
            iconTint = Theme.accent(for: .renren)
        } else {
            symbolName = "tv.and.mediabox"
            iconTint = Theme.accent(for: .tvbox)
        }

        let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        iconView.image = UIImage(systemName: symbolName, withConfiguration: cfg)
        iconView.tintColor = iconTint
        iconContainer.backgroundColor = iconTint.withAlphaComponent(0.12)

        titleLabel.text = item.name
        kindBadge.configure(text: item.kindLabel, fill: Theme.surfaceElevated, ink: Theme.textSecondary)
        urlLabel.text = item.url

        if item.active {
            statusDot.backgroundColor = Theme.positive
            statusLabel.text = "已启用"
            statusLabel.textColor = Theme.positive
        } else {
            statusDot.backgroundColor = Theme.textTertiary
            statusLabel.text = "备用"
            statusLabel.textColor = Theme.textTertiary
        }
    }
}

@MainActor
private final class AddSourceActionCell: UICollectionViewCell {
    static let reuseId = "AddSourceActionCell"

    private let cardContainer = CardSurfaceView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var accentColor = Theme.accent(for: .tvbox)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.backgroundColor = Theme.surface
        cardContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardContainer)

        let cfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        iconView.image = UIImage(systemName: "plus.circle.fill", withConfiguration: cfg)

        titleLabel.text = "添加订阅 / 网盘"
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(stack)

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            stack.centerXAnchor.constraint(equalTo: cardContainer.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: cardContainer.centerYAnchor),
        ])

        observeUserInterfaceStyleChange { cell in
            cell.cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
        }
        cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.cardContainer.alpha = self.isHighlighted ? 0.78 : 1.0
            }
        }
    }

    func configure(accent: UIColor) {
        accentColor = accent
        iconView.tintColor = accent
        titleLabel.textColor = accent
    }
}

// MARK: - Empty State View

@MainActor
private final class LibraryEmptyStateView: UIView {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)

        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = Theme.textTertiary

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.textAlignment = .center

        subtitleLabel.font = Theme.Font.caption()
        subtitleLabel.textColor = Theme.textSecondary
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36),

            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(symbol: String, title: String, subtitle: String) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .light)
        iconView.image = UIImage(systemName: symbol, withConfiguration: cfg)
        titleLabel.text = title
        subtitleLabel.text = subtitle
    }
}

/// What a library tab shows for a platform it could not fill: sign in, or try again.
struct LibraryHint: Sendable {
    let mode: ModeID?
    let message: String
    let action: CoreErrorAction
}

@MainActor
private final class LibraryHintCell: UICollectionViewCell {
    static let reuseId = "LibraryHintCell"

    private let iconView = UIImageView()
    private let messageLabel = UILabel()
    private let actionLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = Theme.surface
        contentView.applyContinuousCorners(Theme.Radius.card)

        iconView.contentMode = .scaleAspectFit
        iconView.layer.cornerRadius = 6
        iconView.clipsToBounds = true
        messageLabel.font = .systemFont(ofSize: 14, weight: .medium)
        messageLabel.textColor = Theme.textSecondary
        messageLabel.numberOfLines = 2
        actionLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        actionLabel.setContentHuggingPriority(.required, for: .horizontal)
        actionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [iconView, messageLabel, actionLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(hint: LibraryHint, accent: UIColor) {
        if let mode = hint.mode {
            ModeIcon.apply(mode, to: iconView)
        } else {
            iconView.image = UIImage(systemName: "arrow.triangle.2.circlepath")
        }
        iconView.tintColor = Theme.textSecondary
        messageLabel.text = hint.message
        actionLabel.textColor = accent
        switch hint.action {
        case .login: actionLabel.text = "去登录"
        case .retry: actionLabel.text = "重试"
        default: actionLabel.text = nil
        }
        actionLabel.isHidden = actionLabel.text == nil
    }
}

// MARK: - UISearchResultsUpdating

extension LibraryViewController: UISearchResultsUpdating {
    /// The first letter typed loads what the search reads from: every platform shelf, the history and the downloads.
    func updateSearchResults(for searchController: UISearchController) {
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != libraryQuery else { return }
        let starting = libraryQuery.isEmpty && !query.isEmpty
        libraryQuery = query
        if starting {
            for tab in [LibraryTab.collections, .bookshelf]
            where remoteShelves(for: tab).contains(where: { shelfResults[$0.mode] == nil }) {
                loadRemoteShelves(for: tab)
            }
            Task { [weak self] in
                await self?.store.refreshHistory()
                await self?.store.refreshDownloads()
            }
        }
        rebuildSections()
    }
}
