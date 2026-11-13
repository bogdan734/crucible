import com.google.inject.AbstractModule;
import com.google.inject.Guice;
import com.google.inject.Singleton;
import java.io.StringReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import net.sf.openrocket.aerodynamics.BarrowmanCalculator;
import net.sf.openrocket.aerodynamics.FlightConditions;
import net.sf.openrocket.aerodynamics.WarningSet;
import net.sf.openrocket.document.OpenRocketDocument;
import net.sf.openrocket.document.OpenRocketDocumentFactory;
import net.sf.openrocket.document.Simulation;
import net.sf.openrocket.file.motor.RASPMotorLoader;
import net.sf.openrocket.formatting.RocketDescriptor;
import net.sf.openrocket.formatting.RocketDescriptorImpl;
import net.sf.openrocket.l10n.Translator;
import net.sf.openrocket.material.Material;
import net.sf.openrocket.motor.MotorConfiguration;
import net.sf.openrocket.motor.ThrustCurveMotor;
import net.sf.openrocket.plugin.PluginModule;
import net.sf.openrocket.preset.ComponentPreset;
import net.sf.openrocket.rocketcomponent.AxialStage;
import net.sf.openrocket.rocketcomponent.BodyTube;
import net.sf.openrocket.rocketcomponent.DeploymentConfiguration;
import net.sf.openrocket.rocketcomponent.ExternalComponent;
import net.sf.openrocket.rocketcomponent.FinSet;
import net.sf.openrocket.rocketcomponent.FlightConfiguration;
import net.sf.openrocket.rocketcomponent.FlightConfigurationId;
import net.sf.openrocket.rocketcomponent.NoseCone;
import net.sf.openrocket.rocketcomponent.Parachute;
import net.sf.openrocket.rocketcomponent.Rocket;
import net.sf.openrocket.rocketcomponent.Transition;
import net.sf.openrocket.rocketcomponent.TrapezoidFinSet;
import net.sf.openrocket.rocketcomponent.position.AxialMethod;
import net.sf.openrocket.simulation.FlightData;
import net.sf.openrocket.simulation.SimulationOptions;
import net.sf.openrocket.startup.Application;
import net.sf.openrocket.startup.Preferences;
import net.sf.openrocket.startup.providers.TranslatorProvider;
import net.sf.openrocket.util.Coordinate;

/**
 * OpenRocket as a ruler for Crucible's rockets (S14): the rockets of RocketAirframeTests and RocketPresets built as OpenRocket
 * components, their centre of pressure by OpenRocket's Barrowman calculator at Mach 0.3 and no angle of attack, and the presets flown
 * on the RASP curves of Crucible's own catalog, straight up from a 1.5 m rod in still standard air. Prints the JSON of
 * Validation/refs/openrocket.json. Run with the OpenRocket 22.02 jar on the class path, the catalog's Swift file and the JSON to write as
 * the arguments (OpenRocket logs to standard output). Java's preferences are kept in memory, so the run reads and writes none of the
 * user's.
 */
public final class OpenRocketRuler {
    /** Java's preference nodes in memory, none of them written anywhere. */
    static final class MemoryNode extends java.util.prefs.AbstractPreferences {
        private final Map<String, String> values = new HashMap<>();
        private final Map<String, MemoryNode> children = new HashMap<>();

        MemoryNode(MemoryNode parent, String name) { super(parent, name); }

        @Override protected void putSpi(String key, String value) { values.put(key, value); }
        @Override protected String getSpi(String key) { return values.get(key); }
        @Override protected void removeSpi(String key) { values.remove(key); }
        @Override protected void removeNodeSpi() { }
        @Override protected String[] keysSpi() { return values.keySet().toArray(new String[0]); }
        @Override protected String[] childrenNamesSpi() { return children.keySet().toArray(new String[0]); }
        @Override protected java.util.prefs.AbstractPreferences childSpi(String name) { return children.computeIfAbsent(name, child -> new MemoryNode(this, child)); }
        @Override protected void syncSpi() { }
        @Override protected void flushSpi() { }
    }

    /** Named by the `java.util.prefs.PreferencesFactory` property before anything asks for a preference. */
    public static final class MemoryFactory implements java.util.prefs.PreferencesFactory {
        private static final MemoryNode USER = new MemoryNode(null, ""), SYSTEM = new MemoryNode(null, "");

        @Override public java.util.prefs.Preferences userRoot() { return USER; }
        @Override public java.util.prefs.Preferences systemRoot() { return SYSTEM; }
    }

    /** OpenRocket's preferences kept in memory, every value its default. */
    static final class MemoryPreferences extends Preferences {
        private final Map<String, Object> values = new HashMap<>();

        @SuppressWarnings("unchecked")
        private <T> T get(String key, T fallback) { return values.containsKey(key) ? (T) values.get(key) : fallback; }

        @Override public boolean getBoolean(String key, boolean fallback) { return get(key, fallback); }
        @Override public void putBoolean(String key, boolean value) { values.put(key, value); }
        @Override public int getInt(String key, int fallback) { return get(key, fallback); }
        @Override public void putInt(String key, int value) { values.put(key, value); }
        @Override public double getDouble(String key, double fallback) { return get(key, fallback); }
        @Override public void putDouble(String key, double value) { values.put(key, value); }
        @Override public String getString(String key, String fallback) { return get(key, fallback); }
        @Override public void putString(String key, String value) { values.put(key, value); }
        @Override public String getString(String directory, String key, String fallback) { return get(directory + "/" + key, fallback); }
        @Override public void putString(String directory, String key, String value) { values.put(directory + "/" + key, value); }
        @Override public java.util.prefs.Preferences getNode(String name) { throw new UnsupportedOperationException("no preference nodes: " + name); }
        @Override public void addUserMaterial(Material material) { throw new UnsupportedOperationException("no user materials"); }
        @Override public Set<Material> getUserMaterials() { return Set.of(); }
        @Override public void removeUserMaterial(Material material) { throw new UnsupportedOperationException("no user materials"); }
        @Override public void setComponentFavorite(ComponentPreset preset, ComponentPreset.Type type, boolean favorite) { throw new UnsupportedOperationException("no favourites"); }
        @Override public Set<String> getComponentFavorites(ComponentPreset.Type type) { return Set.of(); }
    }

    /** A single-stage rocket as Crucible describes one: lengths in m, mass in kg, the motor's designation in the catalog or null. */
    static final class Spec {
        String name;
        Transition.Shape shape;
        double noseLength, diameter, bodyLength;
        int finCount;
        double root, tip, span, sweep, thickness;
        double dryMass, dryCentre;
        String motor;
        double parachuteArea, parachuteDrag, parachuteDelay;
    }

    static Spec airframeTest(String name, Transition.Shape shape) {
        Spec spec = new Spec();
        spec.name = name;
        spec.shape = shape;
        spec.noseLength = 0.07; spec.diameter = 0.025; spec.bodyLength = 0.3;
        spec.finCount = 3; spec.root = 0.05; spec.tip = 0.025; spec.span = 0.04; spec.sweep = 0.025; spec.thickness = 0.002;
        return spec;
    }

    static Spec preset(String name, double nose, double diameter, double body, double root, double tip, double span, double sweep, double thickness,
                       double dryMass, double dryCentre, String motor, double area, double drag) {
        Spec spec = new Spec();
        spec.name = name;
        spec.shape = Transition.Shape.OGIVE;
        spec.noseLength = nose; spec.diameter = diameter; spec.bodyLength = body;
        spec.finCount = 3; spec.root = root; spec.tip = tip; spec.span = span; spec.sweep = sweep; spec.thickness = thickness;
        spec.dryMass = dryMass; spec.dryCentre = dryCentre; spec.motor = motor;
        spec.parachuteArea = area; spec.parachuteDrag = drag; spec.parachuteDelay = 1;
        return spec;
    }

    /** The RASP text the catalog keeps for `designation`, its Swift indentation taken off. */
    static String rasp(String catalog, String designation) {
        Matcher match = Pattern.compile("\"[^\"]+\", \"" + Pattern.quote(designation) + "\", \"[^\"]+\",\\s*#\"\"\"\\n(.*?)\\n\\s*\"\"\"#", Pattern.DOTALL).matcher(catalog);
        if (!match.find()) throw new IllegalArgumentException("no " + designation + " in the catalog");
        StringBuilder text = new StringBuilder();
        for (String line : match.group(1).split("\n")) text.append(line.replaceFirst("^ {12}", "")).append('\n');
        return text.toString();
    }

    public static void main(String[] arguments) throws Exception {
        System.setProperty("java.util.prefs.PreferencesFactory", MemoryFactory.class.getName());
        Locale.setDefault(Locale.ROOT);
        Application.setInjector(Guice.createInjector(new PluginModule(), new AbstractModule() {
            @Override protected void configure() {
                bind(Preferences.class).toInstance(new MemoryPreferences());
                bind(Translator.class).toProvider(TranslatorProvider.class).in(Singleton.class);
                bind(RocketDescriptor.class).to(RocketDescriptorImpl.class).in(Singleton.class);
            }
        }));
        String catalog = new String(Files.readAllBytes(Paths.get(arguments[0])), StandardCharsets.UTF_8);
        List<Spec> rockets = new ArrayList<>();
        rockets.add(airframeTest("airframe-ogive", Transition.Shape.OGIVE));
        rockets.add(airframeTest("airframe-cone", Transition.Shape.CONICAL));
        rockets.add(airframeTest("airframe-parabola", Transition.Shape.PARABOLIC));
        rockets.add(preset("model-c6", 0.075, 0.0248, 0.305, 0.06, 0.03, 0.045, 0.03, 0.0024, 0.038, 0.215, "C6", 0.073, 0.75));
        rockets.add(preset("hpr-h128", 0.23, 0.054, 0.76, 0.13, 0.06, 0.065, 0.065, 0.0032, 0.68, 0.56, "H128W", 0.66, 0.8));
        StringBuilder out = new StringBuilder();
        out.append("{\n \"name\": \"OpenRocket 22.02 on Crucible's rockets: centre of pressure at Mach 0.3 and no angle of attack; the presets flown straight up\",\n");
        out.append(" \"source\": \"OpenRocket 22.02 (github.com/openrocket/openrocket, release-22.02, OpenRocket-22.02.jar, sha256 1e26b83abb6d846e63bcc560f6bf16afe9c370378b614c0aacbfc6ece4ae07c8) run by Validation/openrocket/OpenRocketRuler.java\",\n");
        out.append(" \"kind\": \"computed by another program: a ruler, not a measurement\",\n");
        out.append(" \"accessed\": \"").append(java.time.LocalDate.now()).append("\",\n");
        out.append(" \"conditions\": \"smooth finish (20 um), square fin edges, mass and centre of the stage without its motor overridden, the motor flush with the tail; drag at 0 angle of attack in ISA at sea level; flights in ISA from sea level at 0 latitude, a 1.5 m rod straight up, no wind, time step 0.01 s, parachute at apogee plus 1 s\",\n");
        out.append(" \"rockets\": [\n");
        for (int index = 0; index < rockets.size(); index++) {
            Spec spec = rockets.get(index);
            out.append("  ").append(measure(spec, spec.motor == null ? null : rasp(catalog, spec.motor))).append(index + 1 < rockets.size() ? ",\n" : "\n");
        }
        out.append(" ]\n}\n");
        Files.write(Paths.get(arguments[1]), out.toString().getBytes(StandardCharsets.UTF_8));
        System.exit(0);
    }

    static String measure(Spec spec, String motorFile) throws Exception {
        Rocket rocket = new Rocket();
        AxialStage stage = new AxialStage();
        rocket.addChild(stage);
        NoseCone nose = new NoseCone(spec.shape, spec.noseLength, spec.diameter / 2);
        nose.setShapeParameter(1.0);
        nose.setFinish(ExternalComponent.Finish.SMOOTH);
        stage.addChild(nose);
        BodyTube body = new BodyTube(spec.bodyLength, spec.diameter / 2);
        body.setOuterRadiusAutomatic(false);
        body.setFinish(ExternalComponent.Finish.SMOOTH);
        stage.addChild(body);
        TrapezoidFinSet fins = new TrapezoidFinSet();
        fins.setFinCount(spec.finCount);
        fins.setRootChord(spec.root);
        fins.setTipChord(spec.tip);
        fins.setHeight(spec.span);
        fins.setSweep(spec.sweep);
        fins.setThickness(spec.thickness);
        fins.setCrossSection(FinSet.CrossSection.SQUARE);
        fins.setFinish(ExternalComponent.Finish.SMOOTH);
        fins.setAxialMethod(AxialMethod.BOTTOM);
        fins.setAxialOffset(0);
        body.addChild(fins);
        rocket.enableEvents();
        FlightConfigurationId id = new FlightConfigurationId();
        rocket.createFlightConfiguration(id);
        if (spec.motor != null) {
            Parachute chute = new Parachute();
            chute.setDiameter(Math.sqrt(4 * spec.parachuteArea / Math.PI));
            chute.setCDAutomatic(false);
            chute.setCD(spec.parachuteDrag);
            DeploymentConfiguration deploy = chute.getDeploymentConfigurations().getDefault();
            deploy.setDeployEvent(DeploymentConfiguration.DeployEvent.APOGEE);
            deploy.setDeployDelay(spec.parachuteDelay);
            body.addChild(chute);
            stage.setMassOverridden(true);
            stage.setOverrideMass(spec.dryMass);
            stage.setCGOverridden(true);
            stage.setOverrideCGX(spec.dryCentre);
            stage.setSubcomponentsOverriddenMass(true);
            stage.setSubcomponentsOverriddenCG(true);
            body.setMotorMount(true);
            ThrustCurveMotor motor = new RASPMotorLoader().load(new StringReader(motorFile), spec.motor + ".eng").get(0).build();
            MotorConfiguration mounted = new MotorConfiguration(body, id);
            mounted.setMotor(motor);
            body.setMotorConfig(mounted, id);
        }
        rocket.setSelectedConfiguration(id);
        FlightConfiguration configuration = rocket.getFlightConfiguration(id);
        FlightConditions conditions = new FlightConditions(configuration);
        conditions.setMach(0.3);
        conditions.setAOA(0);
        Coordinate cp = new BarrowmanCalculator().getCP(configuration, conditions, new WarningSet());
        StringBuilder line = new StringBuilder();
        line.append(String.format(Locale.ROOT, "{\"id\": \"%s\", \"centreOfPressureMm\": %.3f, \"normalForceSlope\": %.4f", spec.name, cp.x * 1000, cp.weight));
        // The drag coefficient on the nose's base and its parts, in the standard air at sea level, at five speeds.
        line.append(", \"drag\": [");
        double[] speeds = {20, 50, 100, 170, 240};
        for (int index = 0; index < speeds.length; index++) {
            FlightConditions moving = new FlightConditions(configuration);
            moving.setAOA(0);
            moving.setVelocity(speeds[index]);
            net.sf.openrocket.aerodynamics.AerodynamicForces forces = new BarrowmanCalculator().getAerodynamicForces(configuration, moving, new WarningSet());
            line.append(String.format(Locale.ROOT, "%s{\"speedMs\": %.0f, \"cd\": %.5f, \"friction\": %.5f, \"pressure\": %.5f, \"base\": %.5f}",
                index == 0 ? "" : ", ", speeds[index], forces.getCD(), forces.getFrictionCD(), forces.getPressureCD(), forces.getBaseCD()));
        }
        line.append("]");
        if (spec.motor != null) {
            OpenRocketDocument document = OpenRocketDocumentFactory.createDocumentFromRocket(rocket);
            Simulation simulation = new Simulation(document, rocket);
            simulation.setFlightConfigurationId(id);
            SimulationOptions options = simulation.getOptions();
            options.setLaunchRodLength(1.5);
            options.setLaunchRodAngle(0);
            options.setWindSpeedAverage(0);
            options.setWindSpeedDeviation(0);
            options.setWindTurbulenceIntensity(0);
            options.setLaunchAltitude(0);
            options.setLaunchLatitude(0);
            options.setISAAtmosphere(true);
            options.setTimeStep(0.01);
            simulation.simulate();
            FlightData data = simulation.getSimulatedData();
            line.append(String.format(Locale.ROOT,
                ", \"motor\": \"%s\", \"apogeeM\": %.2f, \"apogeeTimeS\": %.3f, \"maxSpeedMs\": %.2f, \"rodExitSpeedMs\": %.3f",
                spec.motor, data.getMaxAltitude(), data.getTimeToApogee(), data.getMaxVelocity(), data.getLaunchRodVelocity()));
        }
        return line.append("}").toString();
    }
}
