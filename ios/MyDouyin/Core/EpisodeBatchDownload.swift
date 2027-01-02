import UIKit

extension ModeID {
    var supportsEpisodeDownloads: Bool {
        self == .tvbox || self == .hongguo || (isPlugin && !isReaderMode && !isComicMode)
    }
}

/// Positions follow the selected route, even when a plugin numbers episodes sparsely.
struct EpisodeBatchSelection {
    var picked = IndexSet()
    var available: IndexSet
    var ranging = false
    var start: Int?

    mutating func tap(_ row: Int) {
        if ranging {
            guard let start else { start = row; return }
            picked.formUnion(available.intersection(IndexSet(integersIn: min(row, start)...max(row, start))))
            finishRange()
        } else if available.contains(row) {
            picked.formSymmetricDifference(IndexSet(integer: row))
        }
    }

    mutating func finishRange() {
        ranging = false
        start = nil
    }
}

@MainActor
final class EpisodeBatchDownloadSheetController: UITableViewController {
    private let card: MediaCard
    private let store: AppStore
    private let routeId: String
    private let quality: String
    private let episodes: [EpisodeItem]
    private var selection = EpisodeBatchSelection(available: [])
    private var saved: [Int: CoreDownloadItem.Phase] = [:]
    private var loading = true
    private lazy var download = UIBarButtonItem(title: nil, style: .done, target: self, action: #selector(enqueue))
    private lazy var range = UIBarButtonItem(title: "区间选", style: .plain, target: self, action: #selector(toggleRange))

    init(card: MediaCard, store: AppStore, routeId: String, quality: String = "", episodes: [EpisodeItem]) {
        self.card = card
        self.store = store
        self.routeId = routeId
        self.quality = quality
        self.episodes = episodes
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(from presenter: UIViewController) {
        let nav = UINavigationController(rootViewController: self)
        nav.overrideUserInterfaceStyle = store.settings.appearance.resolvedInterfaceStyle
        nav.isToolbarHidden = false
        nav.sheetPresentationController?.prefersGrabberVisible = true
        presenter.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem = download
        toolbarItems = [
            UIBarButtonItem(title: "全选", style: .plain, target: self, action: #selector(pickAllEpisodes)), .flexibleSpace(),
            UIBarButtonItem(title: "反选", style: .plain, target: self, action: #selector(invert)), .flexibleSpace(), range
        ]
        NotificationCenter.default.addObserver(self, selector: #selector(refreshSaved), name: .myDouyinLibraryDidChange, object: store)
        refreshSaved()
        Task {
            await store.refreshDownloads()
            loading = false
            refreshSaved()
        }
    }

    @objc private func refreshSaved() {
        var states: [Int: CoreDownloadItem.Phase] = [:]
        for job in store.downloads where job.source == card.source && job.id == card.id && job.phase != .failed {
            if states[job.episodeIndex] != .completed { states[job.episodeIndex] = job.phase }
        }
        if states != saved || (saved.isEmpty && selection.available.isEmpty) {
            saved = states
            selection.available = IndexSet(episodes.indices.filter { states[episodes[$0].index] == nil })
            selection.picked.formIntersection(selection.available)
            tableView.reloadData()
        }
        updateControls()
    }

    private func updateControls() {
        title = selection.ranging ? (selection.start == nil ? "点起始集" : "点结束集") : "多选下载"
        range.title = selection.ranging ? "退出区间" : "区间选"
        download.title = "下载 (\(selection.picked.count))"
        download.isEnabled = !loading && !selection.picked.isEmpty
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { episodes.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "episode") ?? UITableViewCell(style: .value1, reuseIdentifier: "episode")
        let episode = episodes[indexPath.row]
        let state = saved[episode.index]
        cell.textLabel?.text = episode.hasSeason ? episode.label : (episode.title.isEmpty ? "第\(episode.index + 1)集" : episode.title)
        cell.textLabel?.textColor = state == nil ? .label : .secondaryLabel
        cell.detailTextLabel?.text = state.map { $0 == .completed ? "已下载" : "下载中" }
        cell.accessoryType = selection.picked.contains(indexPath.row) || selection.start == indexPath.row ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        selection.tap(indexPath.row)
        updateControls()
        tableView.reloadData()
    }

    @objc private func pickAllEpisodes() { setPicked(selection.available) }
    @objc private func invert() { setPicked(selection.available.subtracting(selection.picked)) }
    @objc private func toggleRange() {
        let arm = !selection.ranging
        selection.finishRange()
        selection.ranging = arm
        updateControls()
        tableView.reloadData()
    }

    private func setPicked(_ rows: IndexSet) {
        selection.finishRange()
        selection.picked = rows
        updateControls()
        tableView.reloadData()
    }

    @objc private func enqueue() {
        let rows = selection.picked
        let presenter = navigationController?.presentingViewController
        download.isEnabled = false
        dismiss(animated: true) { [self] in
            Task {
                var queued = 0, failed = 0
                for row in rows where selection.available.contains(row) {
                    let episode = episodes[row]
                    do {
                        let title = episode.hasSeason ? episode.label : (episode.title.isEmpty ? "第 \(episode.index + 1) 集" : episode.title)
                        try await store.enqueueDownload(for: card, episodeIndex: episode.index, episodeId: episode.id, episodeTitle: title, routeId: routeId, quality: quality)
                        queued += 1
                    } catch {
                        failed += 1
                    }
                }
                if let presenter {
                    ToastPresenter.show("已加入 \(queued) 集到下载队列" + (failed > 0 ? "，\(failed) 集失败" : ""), in: presenter)
                }
            }
        }
    }
}
