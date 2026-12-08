import CoreGraphics
import Foundation

/// Source-documented astronomical constellation catalog.
///
/// Star coordinates use J2000.0 equatorial coordinates (Right Ascension in hours,
/// Declination in degrees) and apparent visual magnitude (V) derived from the
/// IAU / Hipparcos / Yale Bright Star Catalog (BSC5) dataset, projected via a smooth
/// East-left, North-up stereographic tangent-plane projection centered on each constellation.
public enum AstronomicalConstellationCatalog {
    public struct RawStar: Equatable, Sendable {
        public let id: String
        public let name: String
        public let raHours: Double
        public let decDegrees: Double
        public let visualMagnitude: Double
    }

    public struct ProjectedStar: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        /// Normalized horizontal coordinate (0...1) preserving true celestial aspect ratio.
        public let nx: Double
        /// Normalized vertical coordinate (0...1, North up).
        public let ny: Double
        public let visualMagnitude: Double
        /// Normalized display weight derived inversely from visual magnitude (0.75...1.65).
        public let brightnessWeight: Double
    }

    public struct Edge: Equatable, Sendable {
        public let fromIndex: Int
        public let toIndex: Int
    }

    public struct ConstellationPattern: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let iauCode: String
        public let latinSubtitle: String
        public let stars: [ProjectedStar]
        public let edges: [Edge]
        public let primaryStarName: String
    }

    /// Canonical J2000 equatorial specifications for all 20 featured constellations.
    public static let constellations: [ConstellationPattern] = [
        build(
            id: "orion",
            name: "Orion",
            iauCode: "ORI",
            latinSubtitle: "The Hunter",
            rawStars: [
                RawStar(id: "betelgeuse", name: "Betelgeuse", raHours: 5.919, decDegrees: 7.407, visualMagnitude: 0.45),
                RawStar(id: "bellatrix", name: "Bellatrix", raHours: 5.419, decDegrees: 6.350, visualMagnitude: 1.64),
                RawStar(id: "meissa", name: "Meissa", raHours: 5.585, decDegrees: 9.934, visualMagnitude: 3.39),
                RawStar(id: "mintaka", name: "Mintaka", raHours: 5.533, decDegrees: -0.299, visualMagnitude: 2.25),
                RawStar(id: "alnilam", name: "Alnilam", raHours: 5.603, decDegrees: -1.202, visualMagnitude: 1.69),
                RawStar(id: "alnitak", name: "Alnitak", raHours: 5.679, decDegrees: -1.943, visualMagnitude: 1.74),
                RawStar(id: "saiph", name: "Saiph", raHours: 5.796, decDegrees: -9.670, visualMagnitude: 2.07),
                RawStar(id: "rigel", name: "Rigel", raHours: 5.242, decDegrees: -8.202, visualMagnitude: 0.18)
            ],
            edges: [(2, 0), (2, 1), (0, 1), (0, 5), (1, 3), (3, 4), (4, 5), (5, 6), (3, 7), (6, 7)]
        ),
        build(
            id: "ursa-major",
            name: "Ursa Major",
            iauCode: "UMA",
            latinSubtitle: "The Great Bear",
            rawStars: [
                RawStar(id: "dubhe", name: "Dubhe", raHours: 11.062, decDegrees: 61.751, visualMagnitude: 1.81),
                RawStar(id: "merak", name: "Merak", raHours: 11.031, decDegrees: 56.382, visualMagnitude: 2.34),
                RawStar(id: "phecda", name: "Phecda", raHours: 11.897, decDegrees: 53.695, visualMagnitude: 2.41),
                RawStar(id: "megrez", name: "Megrez", raHours: 12.257, decDegrees: 57.033, visualMagnitude: 3.32),
                RawStar(id: "alioth", name: "Alioth", raHours: 12.900, decDegrees: 55.960, visualMagnitude: 1.76),
                RawStar(id: "mizar", name: "Mizar", raHours: 13.399, decDegrees: 54.925, visualMagnitude: 2.23),
                RawStar(id: "alkaid", name: "Alkaid", raHours: 13.792, decDegrees: 49.313, visualMagnitude: 1.85),
                RawStar(id: "muscida", name: "Muscida", raHours: 8.504, decDegrees: 60.718, visualMagnitude: 3.35)
            ],
            edges: [(0, 1), (1, 2), (2, 3), (3, 0), (3, 4), (4, 5), (5, 6), (0, 7)]
        ),
        build(
            id: "ursa-minor",
            name: "Ursa Minor",
            iauCode: "UMI",
            latinSubtitle: "The Little Bear",
            rawStars: [
                RawStar(id: "polaris", name: "Polaris", raHours: 2.530, decDegrees: 89.264, visualMagnitude: 1.97),
                RawStar(id: "yildun", name: "Yildun", raHours: 17.537, decDegrees: 86.586, visualMagnitude: 4.35),
                RawStar(id: "eps-umi", name: "Epsilon UMi", raHours: 16.766, decDegrees: 82.037, visualMagnitude: 4.21),
                RawStar(id: "zet-umi", name: "Zeta UMi", raHours: 15.734, decDegrees: 77.794, visualMagnitude: 4.29),
                RawStar(id: "eta-umi", name: "Eta UMi", raHours: 16.292, decDegrees: 75.755, visualMagnitude: 4.95),
                RawStar(id: "pherkad", name: "Pherkad", raHours: 15.345, decDegrees: 71.834, visualMagnitude: 3.00),
                RawStar(id: "kochab", name: "Kochab", raHours: 14.845, decDegrees: 74.156, visualMagnitude: 2.07)
            ],
            edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 3)]
        ),
        build(
            id: "cassiopeia",
            name: "Cassiopeia",
            iauCode: "CAS",
            latinSubtitle: "The Queen",
            rawStars: [
                RawStar(id: "caph", name: "Caph", raHours: 0.153, decDegrees: 59.150, visualMagnitude: 2.28),
                RawStar(id: "schedar", name: "Schedar", raHours: 0.675, decDegrees: 56.537, visualMagnitude: 2.24),
                RawStar(id: "gamma-cas", name: "Gamma Cas", raHours: 0.945, decDegrees: 60.717, visualMagnitude: 2.15),
                RawStar(id: "ruchbah", name: "Ruchbah", raHours: 1.430, decDegrees: 60.235, visualMagnitude: 2.66),
                RawStar(id: "segin", name: "Segin", raHours: 1.907, decDegrees: 63.670, visualMagnitude: 3.35)
            ],
            edges: [(0, 1), (1, 2), (2, 3), (3, 4)]
        ),
        build(
            id: "andromeda",
            name: "Andromeda",
            iauCode: "AND",
            latinSubtitle: "The Chained Princess",
            rawStars: [
                RawStar(id: "alpheratz", name: "Alpheratz", raHours: 0.140, decDegrees: 29.090, visualMagnitude: 2.07),
                RawStar(id: "delta-and", name: "Delta And", raHours: 0.655, decDegrees: 30.861, visualMagnitude: 3.27),
                RawStar(id: "mirach", name: "Mirach", raHours: 1.162, decDegrees: 35.621, visualMagnitude: 2.07),
                RawStar(id: "mu-and", name: "Mu And", raHours: 0.946, decDegrees: 38.499, visualMagnitude: 3.86),
                RawStar(id: "nu-and", name: "Nu And", raHours: 0.830, decDegrees: 41.079, visualMagnitude: 4.53),
                RawStar(id: "almach", name: "Almach", raHours: 2.065, decDegrees: 42.330, visualMagnitude: 2.10),
                RawStar(id: "51-and", name: "51 And", raHours: 1.633, decDegrees: 48.628, visualMagnitude: 3.59)
            ],
            edges: [(0, 1), (1, 2), (2, 5), (2, 3), (3, 4), (5, 6)]
        ),
        build(
            id: "pegasus",
            name: "Pegasus",
            iauCode: "PEG",
            latinSubtitle: "The Winged Horse",
            rawStars: [
                RawStar(id: "markab", name: "Markab", raHours: 23.079, decDegrees: 15.205, visualMagnitude: 2.49),
                RawStar(id: "scheat", name: "Scheat", raHours: 23.063, decDegrees: 28.083, visualMagnitude: 2.44),
                RawStar(id: "algenib", name: "Algenib", raHours: 0.220, decDegrees: 15.184, visualMagnitude: 2.83),
                RawStar(id: "alpheratz-p", name: "Alpheratz", raHours: 0.140, decDegrees: 29.090, visualMagnitude: 2.07),
                RawStar(id: "matar", name: "Matar", raHours: 22.717, decDegrees: 30.221, visualMagnitude: 2.93),
                RawStar(id: "enif", name: "Enif", raHours: 21.736, decDegrees: 9.875, visualMagnitude: 2.38),
                RawStar(id: "homam", name: "Homam", raHours: 22.691, decDegrees: 10.831, visualMagnitude: 3.41)
            ],
            edges: [(0, 1), (1, 3), (3, 2), (2, 0), (1, 4), (0, 6), (6, 5)]
        ),
        build(
            id: "cygnus",
            name: "Cygnus",
            iauCode: "CYG",
            latinSubtitle: "The Swan",
            rawStars: [
                RawStar(id: "deneb", name: "Deneb", raHours: 20.690, decDegrees: 45.280, visualMagnitude: 1.25),
                RawStar(id: "sadr", name: "Sadr", raHours: 20.370, decDegrees: 40.257, visualMagnitude: 2.23),
                RawStar(id: "albireo", name: "Albireo", raHours: 19.512, decDegrees: 27.960, visualMagnitude: 3.05),
                RawStar(id: "gienah", name: "Gienah", raHours: 20.770, decDegrees: 33.970, visualMagnitude: 2.48),
                RawStar(id: "fawaris", name: "Fawaris", raHours: 19.750, decDegrees: 45.131, visualMagnitude: 2.86),
                RawStar(id: "zeta-cyg", name: "Zeta Cyg", raHours: 21.216, decDegrees: 30.227, visualMagnitude: 3.21)
            ],
            edges: [(0, 1), (1, 2), (4, 1), (1, 3), (3, 5)]
        ),
        build(
            id: "lyra",
            name: "Lyra",
            iauCode: "LYR",
            latinSubtitle: "The Lyre",
            rawStars: [
                RawStar(id: "vega", name: "Vega", raHours: 18.616, decDegrees: 38.784, visualMagnitude: 0.03),
                RawStar(id: "eps-lyr", name: "Epsilon Lyr", raHours: 18.739, decDegrees: 39.613, visualMagnitude: 3.89),
                RawStar(id: "zet-lyr", name: "Zeta Lyr", raHours: 18.746, decDegrees: 37.605, visualMagnitude: 4.34),
                RawStar(id: "del-lyr", name: "Delta Lyr", raHours: 18.908, decDegrees: 36.899, visualMagnitude: 4.22),
                RawStar(id: "sulafat", name: "Sulafat", raHours: 18.982, decDegrees: 32.690, visualMagnitude: 3.25),
                RawStar(id: "sheliak", name: "Sheliak", raHours: 18.835, decDegrees: 33.363, visualMagnitude: 3.52)
            ],
            edges: [(0, 1), (0, 2), (1, 2), (2, 3), (3, 4), (4, 5), (5, 2)]
        ),
        build(
            id: "scorpius",
            name: "Scorpius",
            iauCode: "SCO",
            latinSubtitle: "The Scorpion",
            rawStars: [
                RawStar(id: "graffias", name: "Graffias", raHours: 16.091, decDegrees: -19.805, visualMagnitude: 2.56),
                RawStar(id: "dschubba", name: "Dschubba", raHours: 16.006, decDegrees: -22.622, visualMagnitude: 2.29),
                RawStar(id: "fang", name: "Fang", raHours: 15.981, decDegrees: -26.114, visualMagnitude: 2.89),
                RawStar(id: "antares", name: "Antares", raHours: 16.490, decDegrees: -26.432, visualMagnitude: 1.06),
                RawStar(id: "eps-sco", name: "Larawag", raHours: 16.836, decDegrees: -34.293, visualMagnitude: 2.29),
                RawStar(id: "zet-sco", name: "Zeta Sco", raHours: 16.909, decDegrees: -42.362, visualMagnitude: 3.62),
                RawStar(id: "eta-sco", name: "Eta Sco", raHours: 17.203, decDegrees: -43.239, visualMagnitude: 3.32),
                RawStar(id: "sargas", name: "Sargas", raHours: 17.622, decDegrees: -42.998, visualMagnitude: 1.86),
                RawStar(id: "shaula", name: "Shaula", raHours: 17.560, decDegrees: -37.104, visualMagnitude: 1.62)
            ],
            edges: [(0, 1), (1, 2), (1, 3), (3, 4), (4, 5), (5, 6), (6, 7), (7, 8)]
        ),
        build(
            id: "leo",
            name: "Leo",
            iauCode: "LEO",
            latinSubtitle: "The Lion",
            rawStars: [
                RawStar(id: "regulus", name: "Regulus", raHours: 10.140, decDegrees: 11.967, visualMagnitude: 1.36),
                RawStar(id: "eta-leo", name: "Eta Leo", raHours: 10.122, decDegrees: 16.763, visualMagnitude: 3.48),
                RawStar(id: "algieba", name: "Algieba", raHours: 10.333, decDegrees: 19.841, visualMagnitude: 2.01),
                RawStar(id: "adhafera", name: "Adhafera", raHours: 10.278, decDegrees: 23.417, visualMagnitude: 3.43),
                RawStar(id: "rasalas", name: "Rasalas", raHours: 9.879, decDegrees: 26.007, visualMagnitude: 3.88),
                RawStar(id: "eps-leo", name: "Epsilon Leo", raHours: 9.764, decDegrees: 23.774, visualMagnitude: 2.97),
                RawStar(id: "zosma", name: "Zosma", raHours: 11.235, decDegrees: 20.524, visualMagnitude: 2.56),
                RawStar(id: "chertan", name: "Chertan", raHours: 11.237, decDegrees: 15.429, visualMagnitude: 3.33),
                RawStar(id: "denebola", name: "Denebola", raHours: 11.818, decDegrees: 14.572, visualMagnitude: 2.14)
            ],
            edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (2, 6), (6, 8), (8, 7), (7, 0), (6, 7)]
        ),
        build(
            id: "gemini",
            name: "Gemini",
            iauCode: "GEM",
            latinSubtitle: "The Twins",
            rawStars: [
                RawStar(id: "castor", name: "Castor", raHours: 7.577, decDegrees: 31.888, visualMagnitude: 1.58),
                RawStar(id: "pollux", name: "Pollux", raHours: 7.755, decDegrees: 28.026, visualMagnitude: 1.16),
                RawStar(id: "wasat", name: "Wasat", raHours: 7.335, decDegrees: 21.982, visualMagnitude: 3.50),
                RawStar(id: "alhena", name: "Alhena", raHours: 6.628, decDegrees: 16.399, visualMagnitude: 1.93),
                RawStar(id: "mekbuda", name: "Mekbuda", raHours: 7.068, decDegrees: 20.570, visualMagnitude: 3.78),
                RawStar(id: "mebsuta", name: "Mebsuta", raHours: 6.732, decDegrees: 25.131, visualMagnitude: 3.06),
                RawStar(id: "tejat", name: "Tejat", raHours: 6.383, decDegrees: 22.514, visualMagnitude: 2.87)
            ],
            edges: [(0, 1), (0, 5), (5, 6), (1, 2), (2, 4), (4, 3)]
        ),
        build(
            id: "taurus",
            name: "Taurus",
            iauCode: "TAU",
            latinSubtitle: "The Bull",
            rawStars: [
                RawStar(id: "aldebaran", name: "Aldebaran", raHours: 4.599, decDegrees: 16.509, visualMagnitude: 0.87),
                RawStar(id: "ain", name: "Ain", raHours: 4.477, decDegrees: 19.180, visualMagnitude: 3.53),
                RawStar(id: "hyadum", name: "Prima Hyadum", raHours: 4.330, decDegrees: 15.628, visualMagnitude: 3.65),
                RawStar(id: "chamukuy", name: "Theta2 Tau", raHours: 4.477, decDegrees: 15.871, visualMagnitude: 3.40),
                RawStar(id: "elnath", name: "Elnath", raHours: 5.438, decDegrees: 28.607, visualMagnitude: 1.65),
                RawStar(id: "zeta-tau", name: "Tianguan", raHours: 5.627, decDegrees: 21.143, visualMagnitude: 2.97),
                RawStar(id: "alcyone", name: "Alcyone", raHours: 3.791, decDegrees: 24.105, visualMagnitude: 2.85),
                RawStar(id: "lambda-tau", name: "Lambda Tau", raHours: 4.011, decDegrees: 12.490, visualMagnitude: 3.41)
            ],
            edges: [(4, 1), (1, 2), (2, 3), (3, 0), (0, 5), (2, 7), (1, 6)]
        ),
        build(
            id: "aquila",
            name: "Aquila",
            iauCode: "AQL",
            latinSubtitle: "The Eagle",
            rawStars: [
                RawStar(id: "altair", name: "Altair", raHours: 19.846, decDegrees: 8.868, visualMagnitude: 0.76),
                RawStar(id: "tarazed", name: "Tarazed", raHours: 19.771, decDegrees: 10.613, visualMagnitude: 2.72),
                RawStar(id: "alshain", name: "Alshain", raHours: 19.922, decDegrees: 6.407, visualMagnitude: 3.71),
                RawStar(id: "delta-aql", name: "Delta Aql", raHours: 19.425, decDegrees: 3.115, visualMagnitude: 3.36),
                RawStar(id: "zeta-aql", name: "Okab", raHours: 19.090, decDegrees: 13.863, visualMagnitude: 2.99),
                RawStar(id: "lambda-aql", name: "Lambda Aql", raHours: 19.104, decDegrees: -4.882, visualMagnitude: 3.43),
                RawStar(id: "theta-aql", name: "Theta Aql", raHours: 20.188, decDegrees: -0.821, visualMagnitude: 3.24)
            ],
            edges: [(1, 0), (0, 2), (1, 4), (2, 6), (0, 3), (3, 4), (3, 5)]
        ),
        build(
            id: "draco",
            name: "Draco",
            iauCode: "DRA",
            latinSubtitle: "The Dragon",
            rawStars: [
                RawStar(id: "thuban", name: "Thuban", raHours: 14.073, decDegrees: 64.376, visualMagnitude: 3.67),
                RawStar(id: "edasich", name: "Edasich", raHours: 15.415, decDegrees: 58.966, visualMagnitude: 3.29),
                RawStar(id: "eta-dra", name: "Athebyne", raHours: 16.400, decDegrees: 61.514, visualMagnitude: 2.73),
                RawStar(id: "zeta-dra", name: "Aldhibah", raHours: 17.146, decDegrees: 65.715, visualMagnitude: 3.17),
                RawStar(id: "altais", name: "Altais", raHours: 19.209, decDegrees: 67.662, visualMagnitude: 3.07),
                RawStar(id: "grumium", name: "Grumium", raHours: 17.892, decDegrees: 56.873, visualMagnitude: 3.73),
                RawStar(id: "eltanin", name: "Eltanin", raHours: 17.943, decDegrees: 51.489, visualMagnitude: 2.24),
                RawStar(id: "rastaban", name: "Rastaban", raHours: 17.507, decDegrees: 52.301, visualMagnitude: 2.79)
            ],
            edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 7), (7, 5)]
        ),
        build(
            id: "perseus",
            name: "Perseus",
            iauCode: "PER",
            latinSubtitle: "The Hero",
            rawStars: [
                RawStar(id: "mirfak", name: "Mirfak", raHours: 3.405, decDegrees: 49.861, visualMagnitude: 1.79),
                RawStar(id: "gamma-per", name: "Gamma Per", raHours: 3.080, decDegrees: 53.506, visualMagnitude: 2.91),
                RawStar(id: "eta-per", name: "Miram", raHours: 2.845, decDegrees: 55.895, visualMagnitude: 3.77),
                RawStar(id: "delta-per", name: "Delta Per", raHours: 3.715, decDegrees: 47.788, visualMagnitude: 3.01),
                RawStar(id: "eps-per", name: "Epsilon Per", raHours: 3.964, decDegrees: 40.010, visualMagnitude: 2.90),
                RawStar(id: "zet-per", name: "Zeta Per", raHours: 3.902, decDegrees: 31.884, visualMagnitude: 2.84),
                RawStar(id: "algol", name: "Algol", raHours: 3.136, decDegrees: 40.956, visualMagnitude: 2.09)
            ],
            edges: [(2, 1), (1, 0), (0, 3), (3, 4), (4, 5), (0, 6)]
        ),
        build(
            id: "canis-major",
            name: "Canis Major",
            iauCode: "CMA",
            latinSubtitle: "The Great Dog",
            rawStars: [
                RawStar(id: "sirius", name: "Sirius", raHours: 6.752, decDegrees: -16.716, visualMagnitude: -1.44),
                RawStar(id: "mirzam", name: "Mirzam", raHours: 6.378, decDegrees: -17.956, visualMagnitude: 1.98),
                RawStar(id: "muliphein", name: "Muliphein", raHours: 7.063, decDegrees: -15.633, visualMagnitude: 4.11),
                RawStar(id: "wezen", name: "Wezen", raHours: 7.140, decDegrees: -26.393, visualMagnitude: 1.83),
                RawStar(id: "adhara", name: "Adhara", raHours: 6.977, decDegrees: -28.972, visualMagnitude: 1.50),
                RawStar(id: "furud", name: "Furud", raHours: 6.338, decDegrees: -30.063, visualMagnitude: 3.02),
                RawStar(id: "aludra", name: "Aludra", raHours: 7.402, decDegrees: -29.303, visualMagnitude: 2.45)
            ],
            edges: [(1, 0), (0, 2), (0, 3), (3, 4), (4, 5), (3, 6)]
        ),
        build(
            id: "crux",
            name: "Crux",
            iauCode: "CRU",
            latinSubtitle: "The Southern Cross",
            rawStars: [
                RawStar(id: "gacrux", name: "Gacrux", raHours: 12.519, decDegrees: -57.113, visualMagnitude: 1.59),
                RawStar(id: "acrux", name: "Acrux", raHours: 12.443, decDegrees: -63.099, visualMagnitude: 0.77),
                RawStar(id: "mimosa", name: "Mimosa", raHours: 12.795, decDegrees: -59.689, visualMagnitude: 1.25),
                RawStar(id: "imai", name: "Imai", raHours: 12.252, decDegrees: -58.749, visualMagnitude: 2.79),
                RawStar(id: "ginan", name: "Ginan", raHours: 12.356, decDegrees: -60.401, visualMagnitude: 3.59)
            ],
            edges: [(0, 1), (2, 3)]
        ),
        build(
            id: "sagittarius",
            name: "Sagittarius",
            iauCode: "SGR",
            latinSubtitle: "The Archer",
            rawStars: [
                RawStar(id: "alnasl", name: "Alnasl", raHours: 18.097, decDegrees: -30.424, visualMagnitude: 2.98),
                RawStar(id: "kaus-media", name: "Kaus Media", raHours: 18.350, decDegrees: -29.828, visualMagnitude: 2.72),
                RawStar(id: "kaus-australis", name: "Kaus Australis", raHours: 18.403, decDegrees: -34.385, visualMagnitude: 1.79),
                RawStar(id: "kaus-borealis", name: "Kaus Borealis", raHours: 18.466, decDegrees: -25.422, visualMagnitude: 2.82),
                RawStar(id: "phi-sgr", name: "Phi Sgr", raHours: 18.761, decDegrees: -26.991, visualMagnitude: 3.17),
                RawStar(id: "ascella", name: "Ascella", raHours: 19.043, decDegrees: -29.880, visualMagnitude: 2.60),
                RawStar(id: "tau-sgr", name: "Tau Sgr", raHours: 19.116, decDegrees: -27.670, visualMagnitude: 3.32),
                RawStar(id: "nunki", name: "Nunki", raHours: 18.921, decDegrees: -26.297, visualMagnitude: 2.05)
            ],
            edges: [(0, 1), (1, 2), (2, 5), (5, 4), (4, 1), (1, 3), (3, 4), (4, 7), (7, 6), (6, 5)]
        ),
        build(
            id: "aquarius",
            name: "Aquarius",
            iauCode: "AQR",
            latinSubtitle: "The Water Bearer",
            rawStars: [
                RawStar(id: "albali", name: "Albali", raHours: 20.794, decDegrees: -9.496, visualMagnitude: 3.78),
                RawStar(id: "sadalsuud", name: "Sadalsuud", raHours: 21.526, decDegrees: -5.571, visualMagnitude: 2.90),
                RawStar(id: "sadalmelik", name: "Sadalmelik", raHours: 22.096, decDegrees: -0.320, visualMagnitude: 2.95),
                RawStar(id: "sadachbia", name: "Sadachbia", raHours: 22.361, decDegrees: -1.387, visualMagnitude: 3.86),
                RawStar(id: "zeta-aqr", name: "Zeta Aqr", raHours: 22.480, decDegrees: -0.020, visualMagnitude: 3.65),
                RawStar(id: "eta-aqr", name: "Eta Aqr", raHours: 22.589, decDegrees: -0.118, visualMagnitude: 4.04),
                RawStar(id: "skat", name: "Skat", raHours: 22.911, decDegrees: -15.821, visualMagnitude: 3.27)
            ],
            edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (3, 6)]
        ),
        build(
            id: "virgo",
            name: "Virgo",
            iauCode: "VIR",
            latinSubtitle: "The Maiden",
            rawStars: [
                RawStar(id: "zavijava", name: "Zavijava", raHours: 11.845, decDegrees: 1.765, visualMagnitude: 3.59),
                RawStar(id: "zaniah", name: "Zaniah", raHours: 12.332, decDegrees: -0.667, visualMagnitude: 3.89),
                RawStar(id: "porrima", name: "Porrima", raHours: 12.694, decDegrees: -1.449, visualMagnitude: 2.74),
                RawStar(id: "auva", name: "Auva", raHours: 12.927, decDegrees: 3.397, visualMagnitude: 3.39),
                RawStar(id: "vindemiatrix", name: "Vindemiatrix", raHours: 13.036, decDegrees: 10.959, visualMagnitude: 2.85),
                RawStar(id: "heze", name: "Heze", raHours: 13.578, decDegrees: -0.596, visualMagnitude: 3.38),
                RawStar(id: "spica", name: "Spica", raHours: 13.420, decDegrees: -11.161, visualMagnitude: 0.98)
            ],
            edges: [(0, 1), (1, 2), (2, 3), (3, 4), (2, 6), (3, 5), (5, 6)]
        )
    ]

    public static func constellation(withID id: String) -> ConstellationPattern? {
        constellations.first { $0.id == id }
    }

    // MARK: - Stereographic Tangent-Plane Projection

    private static func build(
        id: String,
        name: String,
        iauCode: String,
        latinSubtitle: String,
        rawStars: [RawStar],
        edges: [(Int, Int)]
    ) -> ConstellationPattern {
        guard !rawStars.isEmpty else {
            return ConstellationPattern(id: id, name: name, iauCode: iauCode, latinSubtitle: latinSubtitle, stars: [], edges: [], primaryStarName: "")
        }

        // Compute spherical vector centroid so RA 24h->0h wrap & high polar declinations project without distortion
        var sumX = 0.0
        var sumY = 0.0
        var sumZ = 0.0
        for s in rawStars {
            let raRad = s.raHours * (.pi / 12.0)
            let decRad = s.decDegrees * (.pi / 180.0)
            sumX += cos(decRad) * cos(raRad)
            sumY += cos(decRad) * sin(raRad)
            sumZ += sin(decRad)
        }
        let ra0 = atan2(sumY, sumX)
        let dec0 = atan2(sumZ, hypot(sumX, sumY))

        var tangentCoords: [CGPoint] = []
        tangentCoords.reserveCapacity(rawStars.count)
        for s in rawStars {
            let ra = s.raHours * (.pi / 12.0)
            let dec = s.decDegrees * (.pi / 180.0)
            var dRA = ra - ra0
            while dRA > .pi { dRA -= 2.0 * .pi }
            while dRA < -.pi { dRA += 2.0 * .pi }

            let cosc = sin(dec0) * sin(dec) + cos(dec0) * cos(dec) * cos(dRA)
            let k = 2.0 / max(0.08, 1.0 + cosc)
            // East increases left in astronomical charts (-k * cos(dec) * sin(dRA)), North up (-y screen space)
            let tx = -k * cos(dec) * sin(dRA)
            let ty = -(k * (cos(dec0) * sin(dec) - sin(dec0) * cos(dec) * cos(dRA)))
            tangentCoords.append(CGPoint(x: tx, y: ty))
        }

        let minX = tangentCoords.map(\.x).min() ?? 0
        let maxX = tangentCoords.map(\.x).max() ?? 1
        let minY = tangentCoords.map(\.y).min() ?? 0
        let maxY = tangentCoords.map(\.y).max() ?? 1
        let span = max(0.001, max(maxX - minX, maxY - minY))
        let midX = (minX + maxX) * 0.5
        let midY = (minY + maxY) * 0.5

        let projectedStars: [ProjectedStar] = rawStars.enumerated().map { idx, s in
            let pt = tangentCoords[idx]
            // Normalize into 0.14...0.86 keeping exact astronomical proportions
            let nx = 0.5 + ((pt.x - midX) / span) * 0.72
            let ny = 0.5 + ((pt.y - midY) / span) * 0.72
            // Brighter stars (smaller vMag) get higher brightnessWeight
            let weight = min(1.65, max(0.75, 1.48 - (s.visualMagnitude * 0.16)))
            return ProjectedStar(
                id: "\(id):\(s.id)",
                name: s.name,
                nx: nx,
                ny: ny,
                visualMagnitude: s.visualMagnitude,
                brightnessWeight: weight
            )
        }

        let builtEdges = edges.compactMap { pair -> Edge? in
            guard projectedStars.indices.contains(pair.0), projectedStars.indices.contains(pair.1) else {
                return nil
            }
            return Edge(fromIndex: pair.0, toIndex: pair.1)
        }

        let brightest = rawStars.min(by: { $0.visualMagnitude < $1.visualMagnitude })?.name ?? ""

        return ConstellationPattern(
            id: id,
            name: name,
            iauCode: iauCode,
            latinSubtitle: latinSubtitle,
            stars: projectedStars,
            edges: builtEdges,
            primaryStarName: brightest
        )
    }
}
