import CentavoCore
import SwiftUI

extension GuideStage {
    @ViewBuilder var widget: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text("Hoy puedes gastar").ticketCaption()
                Text(verbatim: frame == 0 ? "$258" : "$193")
                    .font(.ticket(.display)).foregroundStyle(Theme.brass).contentTransition(.identity)
                if frame == 3 {
                    ForEach(Self.shares.prefix(3), id: \.category) { share in
                        AdaptiveStack {
                            Text(CategoryStyle.shown(share.category ?? ""))
                            Spacer()
                            Text(Self.whole(share.amount))
                        }.font(.ticket(.footnote))
                    }
                } else { ticket(paid: frame == 0 ? 0 : 65) }
            }
            .padding(Theme.Space.m)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            if frame < 2 && !typeSize.isAccessibilitySize {
                Grid(horizontalSpacing: Theme.Space.s, verticalSpacing: Theme.Space.s) {
                    ForEach(0..<2, id: \.self) { _ in
                        GridRow {
                            ForEach(0..<2, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: Theme.Radius.control)
                                    .fill(Theme.dimmed)
                                    .frame(width: Theme.Size.rowTile, height: Theme.Size.rowTile)
                            }
                        }
                    }
                }
            }
        }
        if !mini {
            options(["Chico", "Mes", "Gastos"], selected: max(0, frame - 1), targets: [0, 2, 3])
            if frame == 0 { action("Pagar un café", 1, icon: "cup.and.saucer") }
        }
    }

    @ViewBuilder var lock: some View {
        let left = 258 - frame * 65
        VStack(spacing: Theme.Space.s) {
            Text("lunes 12").font(.ticket(.footnote))
            Text(verbatim: "9:41").heroFigure()
            AdaptiveStack(spacing: Theme.Space.m) {
                ZStack {
                    Circle().stroke(Theme.dimmed, lineWidth: Theme.Stroke.strong)
                    Circle().trim(from: 0, to: CGFloat(left) / 258).stroke(Theme.ink, lineWidth: Theme.Stroke.strong)
                    Text(verbatim: String(left)).font(.ticket(.footnoteStrong))
                }.frame(width: dial, height: dial)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text("Hoy puedes gastar").font(.ticket(.footnote))
                    Text(Self.whole(Decimal(left))).font(.ticket(.headline))
                    ProgressView(value: Double(258 - left), total: 258).tint(Theme.ink)
                }
            }
        }.frame(maxWidth: .infinity)
        action("Pagar un café", (frame + 1) % 3, icon: "cup.and.saucer")
    }

    @ViewBuilder var backup: some View {
        BackupArt(seconds: frame == 0 ? 0 : frame == 1 ? Theme.Motion.Onboarding.backup / 2 : Theme.Motion.Onboarding.backup)
            .aspectRatio(Theme.Size.guideBackupRatio, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: Theme.Size.stageArt)
            .animation(playing ? Theme.Motion.month : nil, value: frame)
        if !mini {
            Perforation()
            Text("Último respaldo").ticketCaption()
            if frame == 2 { Text("Hoy, 9:41") } else { Text("Ayer, 9:41").foregroundStyle(Theme.muted) }
            action("Respaldar ahora", 2, icon: "arrow.clockwise.icloud").guideTouch(touch == 1)
        }
    }

    @ViewBuilder var cloud: some View {
        AdaptiveStack {
            Label("Tu iPhone", systemImage: "iphone")
            Spacer(minLength: Theme.Space.none)
            Image(systemName: typeSize.isAccessibilitySize ? "arrow.down" : "arrow.right").foregroundStyle(frame > 0 ? Theme.brass : Theme.muted)
            Spacer(minLength: Theme.Space.none)
            Label("Tu iCloud", systemImage: "icloud")
                .foregroundStyle(frame == 2 ? Theme.ink : Theme.muted)
        }.font(.ticket(.footnoteStrong))
        Perforation()
        if frame > 0 {
            row("Cafetería", frame == 1 ? "En tu iPhone" : "En tu iPhone y en tu iCloud", "$65.00",
                icon: "cup.and.saucer", color: Theme.categories[6])
        }
        action("Anotar gasto", frame == 0 ? 2 : 0, icon: "plus").guideTouch(touch == 1)
    }

    @ViewBuilder var csv: some View {
        action("Exportar CSV", frame == 0 ? 1 : 0, icon: "square.and.arrow.up")
        Perforation()
        if frame > 0 {
            Grid(alignment: .leading, horizontalSpacing: Theme.Space.s, verticalSpacing: Theme.Space.m) {
                GridRow { Text("Fecha"); Text("Comercio"); Text("Monto") }.foregroundStyle(Theme.brass)
                GridRow { Text("12 oct"); Text("Cafetería"); Text(verbatim: "65.00") }
                GridRow { Text("12 oct"); Text("Taxi"); Text(verbatim: "92.00") }
                GridRow { Text("11 oct"); Text("Mercado"); Text(verbatim: "640.00") }
            }
            .font(.ticket(.footnote))
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Space.s)
            .ticketOutline(.emphasis)
            .modifier(GuideArrival(animate: playing))
        }
    }

    @ViewBuilder var location: some View {
        exampleSwitch("Guardar dónde pagas")
        Perforation()
        payment("Cafetería", 65, "Café")
        if frame > 0 {
            ZStack {
                // A drawn street grid, never a request for a real map or location.
                Canvas { context, size in
                    for index in 1...5 {
                        var path = Path()
                        let share = CGFloat(index) / 6
                        path.move(to: CGPoint(x: size.width * share, y: 0))
                        path.addLine(to: CGPoint(x: size.width * (share - 1 / 6), y: size.height))
                        path.move(to: CGPoint(x: 0, y: size.height * share))
                        path.addLine(to: CGPoint(x: size.width, y: size.height * (share + 1 / 6)))
                        context.stroke(path, with: .color(Theme.dimmed), lineWidth: Theme.Stroke.strong)
                    }
                }
                if frame == 2 {
                    Image(systemName: "mappin.circle.fill").font(.ticket(.display)).foregroundStyle(Theme.brass)
                        .modifier(GuideArrival(animate: playing))
                }
            }
            .frame(height: Theme.Size.mapPreview)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            .clipped()
        }
    }

    @ViewBuilder var actionButton: some View {
        HStack(spacing: Theme.Space.m) {
            Button { jump(frame == 0 ? 1 : 0) } label: {
                Image(systemName: "iphone").font(.ticket(.display)).foregroundStyle(Theme.ink)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.brass).frame(width: Theme.Space.xxs, height: Theme.Size.stepNumber)
                    }
            }.buttonStyle(.tapTarget).guideTouch(touch == 1)
            if frame == 0 {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Label("Atajo", systemImage: "square.2.layers.3d").font(.ticket(.footnote))
                    Text("Abrir para anotar un gasto").font(.ticket(.bodyStrong))
                }
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("Nuevo gasto").ticketCaption()
                    Text(verbatim: "$0").font(.ticket(.display))
                    Perforation()
                    Text("Comercio").foregroundStyle(Theme.muted)
                }.modifier(GuideArrival(animate: playing))
            }
        }
    }
}
