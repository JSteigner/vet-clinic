/** One leg, swinging from the hip. A pair's far leg swings the opposite way. */
const Leg = ({ hip, far = false }: { hip: 'front' | 'back'; far?: boolean }) => (
  <path
    d={hip === 'front' ? 'M70 91v9' : 'M48 91v9'}
    strokeWidth={5}
    strokeLinecap="round"
    className={`motion-safe:animate-scurry ${hip === 'front' ? 'origin-[70px_91px]' : 'origin-[48px_91px]'} ${
      far ? 'stroke-amber-700 [animation-direction:alternate-reverse]' : 'stroke-amber-500'
    }`}
  />
);

/** A hamster running in its wheel. It stands still for people who prefer reduced motion. */
const HamsterWheel = () => (
  <svg
    viewBox="0 0 120 120"
    role="img"
    aria-label="A hamster running in its wheel"
    className="size-32 shrink-0 fill-none"
  >
    <path
      d="M60 56 32 116M60 56l28 60M22 116h76"
      strokeWidth={4}
      strokeLinecap="round"
      className="stroke-slate-400"
    />

    <g className="origin-[60px_56px] stroke-teal-600 motion-safe:animate-[spin_1.6s_linear_infinite]">
      <circle cx={60} cy={56} r={50} strokeWidth={4} />
      <path
        d="M60 6v100M10 56h100M24.6 20.6l70.8 70.8M95.4 20.6 24.6 91.4"
        strokeWidth={1.5}
        className="opacity-40"
      />
    </g>

    <Leg hip="front" far />
    <Leg hip="back" far />

    <g className="motion-safe:animate-bob">
      <circle cx={35} cy={83} r={3} className="fill-pink-300" />
      <ellipse cx={57} cy={81} rx={22} ry={14} className="fill-amber-500" />
      <ellipse cx={59} cy={87} rx={16} ry={7} className="fill-amber-100" />
      <circle cx={72} cy={64} r={5} className="fill-amber-600" />
      <circle cx={72} cy={64} r={2.5} className="fill-pink-300" />
      <circle cx={78} cy={75} r={12} className="fill-amber-500" />
      <circle cx={83} cy={80} r={6} className="fill-amber-100" />
      <circle cx={82} cy={72} r={2} className="fill-slate-900" />
      <circle cx={90} cy={77} r={1.8} className="fill-pink-400" />
    </g>

    <Leg hip="front" />
    <Leg hip="back" />
  </svg>
);

export default HamsterWheel;
