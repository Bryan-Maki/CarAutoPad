import UIKit

public final class DiagnosticReportViewController: UIViewController {
    public let report: DiagnosticTestReport

    private let headerCard = CarAutoPadTheme.makeCard(cornerRadius: 20)
    private let modeLabel = UILabel()
    private let statusBadgeLabel = UILabel()
    private let findingsStack = UIStackView()

    private let segmentControl = UISegmentedControl(items: [L10n.reportSummarySegment, L10n.reportRawLogsSegment])
    private let textContainerCard = CarAutoPadTheme.makeCard(cornerRadius: 18)
    private let reportTextView = UITextView()

    private let copyButton = UIButton(type: .system)
    private let exportButton = UIButton(type: .system)

    public init(report: DiagnosticTestReport) {
        self.report = report
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        populateReport()
    }

    private func setupUI() {
        title = L10n.reportTitle
        view.backgroundColor = CarAutoPadTheme.canvas
        preferredContentSize = CGSize(width: 720, height: 780)

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: L10n.done,
            style: .done,
            target: self,
            action: #selector(doneTapped)
        )

        let rootStack = UIStackView()
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.axis = .vertical
        rootStack.spacing = 14
        view.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            rootStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            rootStack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20)
        ])

        // 1. Header + Findings Card
        let headerInner = UIStackView()
        headerInner.translatesAutoresizingMaskIntoConstraints = false
        headerInner.axis = .vertical
        headerInner.spacing = 10
        headerCard.addSubview(headerInner)
        NSLayoutConstraint.activate([
            headerInner.topAnchor.constraint(equalTo: headerCard.topAnchor, constant: 16),
            headerInner.bottomAnchor.constraint(equalTo: headerCard.bottomAnchor, constant: -16),
            headerInner.leadingAnchor.constraint(equalTo: headerCard.leadingAnchor, constant: 18),
            headerInner.trailingAnchor.constraint(equalTo: headerCard.trailingAnchor, constant: -18)
        ])

        modeLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        modeLabel.textColor = .label

        statusBadgeLabel.font = .monospacedSystemFont(ofSize: 12, weight: .bold)
        statusBadgeLabel.textAlignment = .center
        statusBadgeLabel.layer.cornerRadius = 8
        statusBadgeLabel.layer.cornerCurve = .continuous
        statusBadgeLabel.clipsToBounds = true
        statusBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [modeLabel, statusBadgeLabel])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.distribution = .equalSpacing
        headerInner.addArrangedSubview(topRow)

        findingsStack.axis = .vertical
        findingsStack.spacing = 8
        headerInner.addArrangedSubview(findingsStack)
        rootStack.addArrangedSubview(headerCard)

        // 2. Summary / Raw Logs Segment
        segmentControl.selectedSegmentIndex = 0
        segmentControl.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        rootStack.addArrangedSubview(segmentControl)

        // 3. Monospaced Text View
        reportTextView.translatesAutoresizingMaskIntoConstraints = false
        reportTextView.isEditable = false
        reportTextView.isSelectable = true
        reportTextView.backgroundColor = .clear
        reportTextView.textColor = .label
        reportTextView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        reportTextView.textContainerInset = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        textContainerCard.addSubview(reportTextView)
        NSLayoutConstraint.activate([
            reportTextView.topAnchor.constraint(equalTo: textContainerCard.topAnchor),
            reportTextView.bottomAnchor.constraint(equalTo: textContainerCard.bottomAnchor),
            reportTextView.leadingAnchor.constraint(equalTo: textContainerCard.leadingAnchor),
            reportTextView.trailingAnchor.constraint(equalTo: textContainerCard.trailingAnchor)
        ])
        rootStack.addArrangedSubview(textContainerCard)

        // 4. Bottom Action Bar
        var copyCfg = UIButton.Configuration.filled()
        copyCfg.title = L10n.reportCopyAllButton
        copyCfg.image = UIImage(systemName: "doc.on.doc")
        copyCfg.imagePadding = 8
        copyCfg.cornerStyle = .large
        copyCfg.baseBackgroundColor = CarAutoPadTheme.accentBlue
        copyCfg.baseForegroundColor = .white
        copyButton.configuration = copyCfg
        copyButton.heightAnchor.constraint(equalToConstant: 46).isActive = true
        copyButton.addTarget(self, action: #selector(copyAllTapped), for: .touchUpInside)

        var expCfg = UIButton.Configuration.tinted()
        expCfg.title = L10n.reportExportTxtButton
        expCfg.image = UIImage(systemName: "square.and.arrow.up")
        expCfg.imagePadding = 8
        expCfg.cornerStyle = .large
        expCfg.baseForegroundColor = CarAutoPadTheme.accentBlue
        exportButton.configuration = expCfg
        exportButton.heightAnchor.constraint(equalToConstant: 46).isActive = true
        exportButton.addTarget(self, action: #selector(exportTapped), for: .touchUpInside)

        let btnRow = UIStackView(arrangedSubviews: [copyButton, exportButton])
        btnRow.axis = .horizontal
        btnRow.spacing = 12
        btnRow.distribution = .fillEqually
        rootStack.addArrangedSubview(btnRow)
    }

    private func populateReport() {
        modeLabel.text = report.mode.displayTitle

        let badgeColor: UIColor
        switch report.overallStatus {
        case .pass: badgeColor = CarAutoPadTheme.accentGreen
        case .warn: badgeColor = CarAutoPadTheme.accentOrange
        case .critical: badgeColor = CarAutoPadTheme.accentRed
        }
        statusBadgeLabel.text = "  \(report.overallStatus.rawValue)  "
        statusBadgeLabel.textColor = badgeColor
        statusBadgeLabel.backgroundColor = badgeColor.withAlphaComponent(0.16)

        findingsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for finding in report.findings {
            let row = UIView()
            row.backgroundColor = CarAutoPadTheme.elevated
            row.layer.cornerRadius = 12
            row.layer.cornerCurve = .continuous

            let titleLbl = UILabel()
            titleLbl.font = .systemFont(ofSize: 13, weight: .semibold)
            titleLbl.textColor = finding.severity == .pass ? CarAutoPadTheme.accentGreen : (finding.severity == .critical ? CarAutoPadTheme.accentRed : CarAutoPadTheme.accentOrange)
            titleLbl.text = "[\(finding.code.rawValue)] \(finding.title)"
            titleLbl.numberOfLines = 0

            let adviceLbl = UILabel()
            adviceLbl.font = .systemFont(ofSize: 12, weight: .regular)
            adviceLbl.textColor = .secondaryLabel
            adviceLbl.text = finding.recommendation
            adviceLbl.numberOfLines = 0

            let vStack = UIStackView(arrangedSubviews: [titleLbl, adviceLbl])
            vStack.translatesAutoresizingMaskIntoConstraints = false
            vStack.axis = .vertical
            vStack.spacing = 3
            row.addSubview(vStack)
            NSLayoutConstraint.activate([
                vStack.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),
                vStack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -10),
                vStack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
                vStack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12)
            ])
            findingsStack.addArrangedSubview(row)
        }

        updateTextContent()
    }

    private func updateTextContent() {
        if segmentControl.selectedSegmentIndex == 0 {
            reportTextView.text = report.summaryText
        } else {
            reportTextView.text = report.rawLogsText.isEmpty ? "(No logs captured in test window)" : report.rawLogsText
        }
    }

    @objc private func segmentChanged() {
        updateTextContent()
    }

    @objc private func copyAllTapped() {
        UIPasteboard.general.string = report.fullExportText
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        var cfg = copyButton.configuration
        cfg?.title = L10n.reportCopiedToast
        copyButton.configuration = cfg
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            var resetCfg = self.copyButton.configuration
            resetCfg?.title = L10n.reportCopyAllButton
            self.copyButton.configuration = resetCfg
        }
    }

    @objc private func exportTapped() {
        guard let url = LogExporter.exportTextToTemporaryFile(report.fullExportText, filenamePrefix: "CarAutoPad-TestReport") else { return }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = exportButton
            pop.sourceRect = exportButton.bounds
        }
        present(activity, animated: true)
    }

    @objc private func doneTapped() {
        dismiss(animated: true)
    }
}
