import CentavoCore
import SwiftUI

/// Kept only while trying a destination. No guide progress in defaults or backups.
struct GuideLocation: Identifiable {
    let id = UUID()
    var path: [GuideTopic] = []
    var tips = false
    var query = ""
}

struct UseGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var location: GuideLocation
    @State private var fold: CGFloat?
    @State private var previews = GuidePreviews()
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var searching: Bool
    let open: (GuideLocation, GuideTopic) -> Void

    init(start: GuideLocation, open: @escaping (GuideLocation, GuideTopic) -> Void) {
        _location = State(initialValue: start)
        self.open = open
    }

    var body: some View {
        NavigationStack(path: $location.path) {
            index
                .background(Theme.background.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cerrar", systemImage: "xmark") { dismiss() }
                            .accessibilityIdentifier("guia-cerrar")
                    }
                }
                .navigationDestination(for: GuideTopic.self) { topic in
                    GuidePage(topic: topic, fold: fold, active: location.path.last == topic) {
                        open(location, topic)
                    }
                }
        }
        .readsFold($fold)
        .foregroundStyle(Theme.ink)
        .tint(Theme.brass)
        .onChange(of: location.path) { searching = false }
    }

    @ViewBuilder private var index: some View {
        if let fold {
            HStack(alignment: .top, spacing: Theme.Space.none) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        header
                        if !filtering { firstCard }
                    }.guideMargins()
                }
                .frame(width: fold)
                ScrollView { rows.guideMargins() }
                    .scrollDismissesKeyboard(.immediately)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    header
                    if !filtering { firstCard }
                    rows
                }.guideMargins()
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private var filtering: Bool { !location.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @ViewBuilder private var header: some View {
        Text("Cómo usar Spendiem").guideTitle().accessibilityIdentifier("guia-titulo")
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField("¿Qué quieres hacer?", text: $location.query,
                      prompt: (typeSize.isAccessibilitySize ? Text("Buscar") : Text("¿Qué quieres hacer?")).foregroundStyle(Theme.muted),
                      axis: .vertical)
                .focused($searching)
                .ticketField(.body)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { searching = false }
                .accessibilityIdentifier("guia-buscar")
            if !location.query.isEmpty {
                Button("Borrar búsqueda", systemImage: "xmark.circle.fill") { location.query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.tapTarget)
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .frame(minHeight: Theme.Size.choiceTile)
        .ticketPanel()
        .contentShape(Rectangle())
        .onTapGesture { searching = true }
        if !filtering {
            HStack(spacing: Theme.Space.none) {
                segment("Guía", tips: false)
                segment("Trucos", tips: true)
            }
            .padding(Theme.Space.xxs)
            .ticketPanel()
        }
    }

    private func segment(_ title: LocalizedStringResource, tips: Bool) -> some View {
        let chosen = location.tips == tips
        return Button {
            searching = false
            location.tips = tips
        } label: {
            Text(title).font(.ticket(.bodyMedium))
                .foregroundStyle(chosen ? Theme.brass : Theme.muted)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget)
                .background(chosen ? Theme.raised : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier(tips ? "guia-trucos" : "guia-indice")
    }

    @ViewBuilder private var firstCard: some View {
        if location.tips {
            Text("Atajos que casi nadie descubre.").font(.ticket(.body)).foregroundStyle(Theme.muted)
            preview(.dedo)
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Text("Paga, y se anota solo").guideHeading()
                preview(.wallet)
                Button { location.path.append(.wallet) } label: {
                    if ShortcutInstallView.available { PrimaryButtonLabel("Conectar Wallet") }
                    else { PrimaryButtonLabel("Conectar Wallet en 8 pasos") }
                }
                .ticketProminent()
                .accessibilityIdentifier("guia-conectar")
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            if filtering {
                let found = GuideIndex.shared.results(for: location.query)
                if found.isEmpty {
                    Text("No encontré eso. Prueba con otra palabra, o elige aquí:")
                        .font(.ticket(.body)).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("guia-sin-resultados")
                }
                GuideRows(topics: found.isEmpty ? [.hoy, .wallet, .mano, .cobro] : found)
            } else if location.tips {
                GuideRows(topics: GuideGroup.trucos.topics)
            } else {
                ForEach(GuideGroup.allCases.dropLast(), id: \.self) { group in
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        Text(group.title).guideHeading()
                        if let topic = group.preview { preview(topic) }
                        GuideRows(topics: group.topics)
                    }
                }
            }
        }
    }

    private func preview(_ topic: GuideTopic) -> some View {
        NavigationLink(value: topic) {
            GuidePreview(topic: topic, queue: previews, active: location.path.isEmpty)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(topic.lesson.title))
        .accessibilityIdentifier("guia-muestra-\(topic.rawValue)")
    }
}

struct GuideRows: View {
    let topics: [GuideTopic]
    var next = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(spacing: Theme.Space.none) {
            ForEach(topics, id: \.self) { topic in
                let lesson = topic.lesson
                NavigationLink(value: topic) {
                    HStack(spacing: Theme.Space.m) {
                        if !size.isAccessibilitySize {
                            Image(systemName: lesson.icon).font(Theme.Symbol.regular).foregroundStyle(Theme.brass)
                                .frame(width: Theme.Size.iconColumnNarrow)
                                .accessibilityHidden(true)
                        }
                        Text(lesson.title).font(.ticket(.body)).foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        RowChevron()
                    }
                    .padding(.vertical, Theme.Space.s)
                    .frame(minHeight: Theme.Size.tallRow)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(next ? "guia-sigue" : "guia-tema-\(topic.rawValue)")
                if topic != topics.last { Perforation() }
            }
        }
    }
}

extension View {
    func guideMargins(top: CGFloat = Theme.Space.xl) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.screen)
            .padding(.top, top)
            .padding(.bottom, Theme.Space.xl)
    }

    func guideTitle() -> some View {
        font(.ticket(.pageTitle)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    func guideHeading() -> some View {
        font(.ticket(.heading)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
}
