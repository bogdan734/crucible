// The bridge between Crucible and Project Chrono's vehicles: one request in JSON on standard input, one answer in JSON on standard
// output. A test drives a vehicle on flat rigid ground and says what it measured: acceleration at full throttle from rest (the
// throttle eased while a wheel spins);
// braking as a magazine does it, full throttle to `from` and then the brake held down to a stop, an antilock system easing each
// wheel's brake as it starts to lock (unless "antilock": false); the skidpad, a circle of `radius` (300 ft when left out) driven
// faster and faster until the car runs wide of it.
//
// Request: {"model": "bmw_e90" | "sedan", or "definition": the folder of a vehicle's JSON files (vehicle, engine, transmission,
//           tire .json, as Crucible's ChronoVehicleFiles writes them), "test": "acceleration" | "braking", "speeds": [m/s, ...],
//           "friction": μ, "step": s, "duration": s, "from": m/s (braking), "antilock": true | false (braking, true when left out),
//           "profile": [[m along, m up], ...] the road's heights (a level 2 km road when left out), "radius": m (skidpad),
//           "aero": {"cd", "area": m²} for the drag of the body}
// Answer:  {"ok": true, "model", "mass": kg, "reached": [{"speed", "time", "distance"}], "stop": {"time", "distance"},
//           "top": m/s, "samples": [[t, v, x, gear], ...] every 0.05 s, "skidpad": {"radius", "speed", "lateral": m/s²}} or
//           {"ok": false, "error": "..."}; a stop's time and distance count from the moment the brake went on; the skidpad's
//           lateral is v²/R at the fastest the car still held within half a metre of the circle.

#include <cmath>
#include <iostream>
#include <iterator>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

#include "chrono/core/ChDataPath.h"
#include "chrono_models/vehicle/bmw/BMW_E90.h"
#include "chrono_models/vehicle/sedan/Sedan.h"
#include "chrono_thirdparty/rapidjson/document.h"
#include "chrono_thirdparty/rapidjson/stringbuffer.h"
#include "chrono_thirdparty/rapidjson/writer.h"
#include "chrono_vehicle/ChPowertrainAssembly.h"
#include "chrono_vehicle/ChVehicleDataPath.h"
#include "chrono_vehicle/utils/ChUtilsJSON.h"
#include "chrono_vehicle/wheeled_vehicle/vehicle/WheeledVehicle.h"
#include "chrono_vehicle/driver/ChPathFollowerDriver.h"
#include "chrono_vehicle/terrain/RigidTerrain.h"
#include "chrono_vehicle/utils/ChVehiclePath.h"

using namespace chrono;
using namespace chrono::vehicle;

namespace {

// A vehicle of Chrono's models behind one face: the parts a test needs.
struct Model {
    virtual ~Model() = default;
    virtual ChWheeledVehicle& Vehicle() = 0;
    virtual void Synchronize(double time, const DriverInputs& inputs, const ChTerrain& terrain) = 0;
    virtual void Advance(double step) = 0;
};

template <typename Car>
struct Built : Model {
    Car car;
    Built(const ChCoordsys<>& at, double step) {
        car.SetContactMethod(ChContactMethod::SMC);
        car.SetChassisFixed(false);
        car.SetInitPosition(at);
        car.SetTireType(TireModelType::TMEASY);
        car.SetTireStepSize(step);
        car.SetBrakeType(BrakeType::SHAFTS);
        car.Initialize();
    }
    ChWheeledVehicle& Vehicle() override { return car.GetVehicle(); }
    void Synchronize(double time, const DriverInputs& inputs, const ChTerrain& terrain) override { car.Synchronize(time, inputs, terrain); }
    void Advance(double step) override { car.Advance(step); }
};

// A vehicle built from the JSON files in Chrono's vehicle data path: vehicle.json and its parts, engine.json, transmission.json and
// tire.json on every wheel.
struct Defined : Model {
    std::unique_ptr<WheeledVehicle> vehicle;
    Defined(const ChCoordsys<>& at) {
        vehicle = std::make_unique<WheeledVehicle>(GetVehicleDataFile("vehicle.json"), ChContactMethod::SMC);
        vehicle->Initialize(at);
        vehicle->GetSystem()->SetCollisionSystemType(ChCollisionSystem::Type::BULLET);
        auto engine = ReadEngineJSON(GetVehicleDataFile("engine.json"));
        auto transmission = ReadTransmissionJSON(GetVehicleDataFile("transmission.json"));
        vehicle->InitializePowertrain(chrono_types::make_shared<ChPowertrainAssembly>(engine, transmission));
        for (auto& axle : vehicle->GetAxles())
            for (auto& wheel : axle->GetWheels()) vehicle->InitializeTire(ReadTireJSON(GetVehicleDataFile("tire.json")), wheel, VisualizationType::NONE);
    }
    ChWheeledVehicle& Vehicle() override { return *vehicle; }
    void Synchronize(double time, const DriverInputs& inputs, const ChTerrain& terrain) override { vehicle->Synchronize(time, inputs, terrain); }
    void Advance(double step) override { vehicle->Advance(step); }
};

// The antilock system: each wheel's brake let off while the wheel turns more than 15 % slower than it rolls, and pressed again while
// less than 8 %, at 8 of its full travel a second, so that the tyre works near the peak of its grip instead of sliding; it starts
// where the driver's foot puts it, full.
struct Antilock {
    std::vector<double> pressure;
    void Apply(ChWheeledVehicle& vehicle, double time, double step) {
        if (pressure.empty()) pressure.assign(2 * vehicle.GetNumberAxles(), 1.0);
        const ChVector3d forward = vehicle.GetRot().GetAxisX();
        size_t index = 0;
        for (unsigned int axle = 0; axle < vehicle.GetNumberAxles(); axle++) {
            for (auto side : {LEFT, RIGHT}) {
                auto wheel = vehicle.GetWheel(axle, side);
                const auto state = wheel->GetState();
                const double ground = std::abs(Vdot(state.lin_vel, forward)), rolling = std::abs(state.omega) * wheel->GetTire()->GetRadius();
                const double slip = ground > 0.5 ? (rolling - ground) / ground : 0.0;
                double& pressed = pressure[index++];
                if (slip < -0.15)
                    pressed = std::max(0.0, pressed - 8 * step);
                else if (slip > -0.08)
                    pressed = std::min(1.0, pressed + 8 * step);
                vehicle.GetBrake(axle, side)->Synchronize(time, pressed);
            }
        }
    }
};

// The traction control: the throttle let off in proportion to how far the slip of a driven axle's wheels (how much faster they turn
// than they roll along) is above 12 %, at 40 of its full travel a second for each tenth, and given back at half that rate when it
// is below, never under a tenth, so that a quick car at full throttle starts on the peak of its tyres' grip instead of spinning them:
// the engine's speed runs up with a spinning wheel's, and the automatic gearbox shifts on it. The 12 % and the rates are the best
// of a few tried on the 335i's start: lower slips and slower rates start slower, faster rates chatter.
struct Traction {
    double allowed = 1.0;
    double Limit(ChWheeledVehicle& vehicle, double step) {
        const ChVector3d forward = vehicle.GetRot().GetAxisX();
        double slip = 0;
        for (unsigned int axle = 0; axle < vehicle.GetNumberAxles(); axle++) {
            double mean = 0;
            for (auto side : {LEFT, RIGHT}) {
                auto wheel = vehicle.GetWheel(axle, side);
                const auto state = wheel->GetState();
                const double ground = std::abs(Vdot(state.lin_vel, forward)), rolling = std::abs(state.omega) * wheel->GetTire()->GetRadius();
                mean += (rolling - ground) / std::max(ground, 1.0) / 2;
            }
            slip = std::max(slip, mean);
        }
        const double error = slip - 0.12;
        allowed = std::min(1.0, std::max(0.1, allowed - (error > 0 ? 400 : 200) * error * step));
        return allowed;
    }
};

std::unique_ptr<Model> Make(const std::string& name, const ChCoordsys<>& at, double step) {
    if (name == "bmw_e90") return std::make_unique<Built<bmw::BMW_E90>>(at, step);
    if (name == "sedan") return std::make_unique<Built<sedan::Sedan>>(at, step);
    return nullptr;
}

std::string Failure(const std::string& message) {
    rapidjson::StringBuffer out;
    rapidjson::Writer<rapidjson::StringBuffer> json(out);
    json.StartObject();
    json.Key("ok");
    json.Bool(false);
    json.Key("error");
    json.String(message.c_str());
    json.EndObject();
    return out.GetString();
}

}  // namespace

int main() {
    // Chrono talks on standard output ("Loaded JSON ..."): send that to standard error and keep standard output for the answer.
    std::ostream answer(std::cout.rdbuf());
    std::cout.rdbuf(std::cerr.rdbuf());
    SetChronoDataPath(CHRONO_DATA_DIR);
    SetVehicleDataPath(std::string(CHRONO_DATA_DIR) + "vehicle/");
    std::string text((std::istreambuf_iterator<char>(std::cin)), std::istreambuf_iterator<char>());
    rapidjson::Document request;
    if (request.Parse(text.c_str()).HasParseError() || !request.IsObject()) {
        answer << Failure("the request is not a JSON object") << std::endl;
        return 1;
    }
    auto number = [&](const char* key, double fallback) { return request.HasMember(key) && request[key].IsNumber() ? request[key].GetDouble() : fallback; };
    std::string name = request.HasMember("model") && request["model"].IsString() ? request["model"].GetString() : "";
    std::string test = request.HasMember("test") && request["test"].IsString() ? request["test"].GetString() : "acceleration";
    if (test != "acceleration" && test != "braking" && test != "skidpad") {
        answer << Failure("test is acceleration, braking or skidpad") << std::endl;
        return 1;
    }
    const bool skidpad = test == "skidpad";
    const double radius = number("radius", 45.72);
    double step = number("step", 1e-3), duration = number("duration", 30), friction = number("friction", 0.9);
    const bool antilock = !(request.HasMember("antilock") && request["antilock"].IsBool() && !request["antilock"].GetBool());
    Antilock brakes;
    if (test == "braking" && !(request.HasMember("from") && request["from"].IsNumber())) {
        answer << Failure("braking needs from, the speed it starts at") << std::endl;
        return 1;
    }
    double from = test == "braking" ? request["from"].GetDouble() : 0;
    std::vector<double> speeds;
    if (request.HasMember("speeds") && request["speeds"].IsArray())
        for (auto& value : request["speeds"].GetArray())
            if (value.IsNumber()) speeds.push_back(value.GetDouble());

    // A straight road along x: 2 km and level, or as the profile's heights have it, 20 m wide. The car starts 5 m from its west
    // end, half a metre above the ground.
    std::vector<std::pair<double, double>> profile;
    if (request.HasMember("profile") && request["profile"].IsArray())
        for (auto& point : request["profile"].GetArray())
            if (point.IsArray() && point.Size() == 2 && point[0].IsNumber() && point[1].IsNumber())
                profile.emplace_back(point[0].GetDouble(), point[1].GetDouble());
    for (size_t i = 1; i < profile.size(); i++)
        if (profile[i].first <= profile[i - 1].first) profile.clear();
    if (request.HasMember("profile") && profile.size() < 2) {
        answer << Failure("profile needs two or more [m along, m up] points with m along rising") << std::endl;
        return 1;
    }
    const bool level = profile.empty();
    if (level) profile = {{-1000, 0}, {1000, 0}};
    auto heightAt = [&profile](double x) {
        for (size_t i = 1; i < profile.size(); i++)
            if (x <= profile[i].first) {
                const double share = (x - profile[i - 1].first) / (profile[i].first - profile[i - 1].first);
                return profile[i - 1].second + share * (profile[i].second - profile[i - 1].second);
            }
        return profile.back().second;
    };
    const double west = profile.front().first, length = profile.back().first - west;
    const ChCoordsys<> at(ChVector3d(west + 5, 0, heightAt(west + 5) + 0.5), QUNIT);
    std::unique_ptr<Model> model;
    if (request.HasMember("definition") && request["definition"].IsString()) {
        std::string folder = request["definition"].GetString();
        SetVehicleDataPath(folder + "/");
        try {
            model = std::make_unique<Defined>(at);
        } catch (const std::exception& error) {
            answer << Failure("the vehicle in " + folder + " cannot be built: " + error.what()) << std::endl;
            return 1;
        }
        name = folder;
    } else {
        model = Make(name, at, step);
    }
    if (!model) {
        answer << Failure("model " + name + " is none of bmw_e90, sedan") << std::endl;
        return 1;
    }
    auto& vehicle = model->Vehicle();
    if (request.HasMember("aero") && request["aero"].IsObject()) {
        auto& aero = request["aero"];
        if (!aero.HasMember("cd") || !aero["cd"].IsNumber() || !aero.HasMember("area") || !aero["area"].IsNumber()) {
            answer << Failure("aero needs cd and area") << std::endl;
            return 1;
        }
        vehicle.GetChassis()->SetAerodynamicDrag(aero["cd"].GetDouble(), aero["area"].GetDouble(), 1.2);
    }
    RigidTerrain terrain(vehicle.GetSystem());
    auto ground = chrono_types::make_shared<ChContactMaterialSMC>();
    ground->SetFriction(static_cast<float>(friction));
    ground->SetRestitution(0.01f);
    ground->SetYoungModulus(2e7f);
    ground->SetPoissonRatio(0.3f);
    // One plate per stretch of the profile, its top along the stretch and tilted with it. Chrono finds a plate's height as a
    // plane's; under a road of triangles its ray found the ground a centimetre or two high and the tyres carried nothing.
    for (size_t i = 0; i + 1 < profile.size(); i++) {
        const double run = profile[i + 1].first - profile[i].first, rise = profile[i + 1].second - profile[i].second;
        const ChVector3d middle((profile[i].first + profile[i + 1].first) / 2, 0, (profile[i].second + profile[i + 1].second) / 2);
        // The skidpad's circle lies left of the road's start: the ground is wide enough for it there.
        terrain.AddPatch(ground, ChCoordsys<>(middle, QuatFromAngleY(-std::atan2(rise, run))), std::hypot(run, rise), skidpad ? 4 * radius + 80 : 20);
    }
    terrain.Initialize();

    // The driver keeps to the line and asks for more speed than the car has: full throttle, no brake.
    std::vector<ChVector3d> line;
    for (auto& point : profile) line.emplace_back(point.first, 0, point.second + 0.5);
    // On the skidpad: 40 m straight, then round the circle, its centre left of the line's end, twenty times.
    const double approach = 40;
    const ChVector3d centre(line.front().x() + approach, radius, 0);
    auto path = skidpad ? CirclePath(line.front(), radius, approach, true, 20)
                        : level ? StraightLinePath(line.front(), line.back(), 1) : chrono_types::make_shared<ChBezierCurve>(line);
    ChPathFollowerDriver driver(vehicle, path, "road", 1000.0);
    driver.GetSteeringController().SetLookAheadDistance(5.0);
    driver.GetSteeringController().SetGains(0.5, 0, 0);
    driver.GetSpeedController().SetGains(0.4, 0, 0);
    driver.Initialize();

    // Distance along the road: the speed summed over the steps.
    double travelled = 0;
    std::vector<std::vector<double>> reached;  // speed, time, distance
    std::vector<std::vector<double>> samples;
    double top = 0, next = 0, stopTime = -1, stopDistance = -1, brakeTime = -1, brakeAt = 0;
    double held = 0, heldSpeed = 0;  // the skidpad's best v²/R within half a metre of the circle
    size_t pending = 0;
    Traction traction;
    while (true) {
        double time = vehicle.GetSystem()->GetChTime();
        double speed = vehicle.GetSpeed(), distance = travelled;
        top = std::max(top, speed);
        while (pending < speeds.size() && test == "acceleration" && speed >= speeds[pending]) {
            reached.push_back({speeds[pending], time, distance});
            pending++;
        }
        if (time >= next - 1e-9) {
            samples.push_back({time, speed, distance, static_cast<double>(vehicle.GetTransmission()->GetCurrentGear())});
            next += 0.05;
        }
        if (test == "braking" && brakeTime < 0 && speed >= from) {
            brakeTime = time;
            brakeAt = distance;
        }
        if (brakeTime >= 0 && speed < 0.05) {
            stopTime = time - brakeTime;
            stopDistance = distance - brakeAt;
            break;
        }
        if (skidpad) {
            // The speed asked rises by 0.25 m/s each second; once on the circle the car is measured against it.
            driver.SetDesiredSpeed(5 + 0.25 * time);
            const ChVector3d at = vehicle.GetPos();
            if (at.x() > centre.x() || at.y() > 1) {
                const double wide = std::hypot(at.x() - centre.x(), at.y() - centre.y()) - radius;
                if (std::abs(wide) <= 0.5 && speed * speed / radius > held) {
                    held = speed * speed / radius;
                    heldSpeed = speed;
                }
                if (std::abs(wide) > 2) break;
            }
        }
        if (time >= duration || (test == "acceleration" && !speeds.empty() && pending == speeds.size())) break;
        DriverInputs inputs = driver.GetInputs();
        if (!skidpad) inputs.m_throttle = std::min(inputs.m_throttle, traction.Limit(vehicle, step));
        if (brakeTime >= 0) {
            inputs.m_throttle = 0;
            inputs.m_braking = 1;
        }
        driver.Synchronize(time);
        terrain.Synchronize(time);
        model->Synchronize(time, inputs, terrain);
        if (brakeTime >= 0 && antilock) brakes.Apply(vehicle, time, step);
        driver.Advance(step);
        terrain.Advance(step);
        model->Advance(step);
        travelled += vehicle.GetSpeed() * step;
    }

    rapidjson::StringBuffer out;
    rapidjson::Writer<rapidjson::StringBuffer> json(out);
    json.StartObject();
    json.Key("ok");
    json.Bool(true);
    json.Key("model");
    json.String(name.c_str());
    json.Key("mass");
    json.Double(vehicle.GetMass());
    json.Key("top");
    json.Double(top);
    json.Key("reached");
    json.StartArray();
    for (auto& row : reached) {
        json.StartObject();
        json.Key("speed");
        json.Double(row[0]);
        json.Key("time");
        json.Double(row[1]);
        json.Key("distance");
        json.Double(row[2]);
        json.EndObject();
    }
    json.EndArray();
    if (stopTime >= 0) {
        json.Key("stop");
        json.StartObject();
        json.Key("time");
        json.Double(stopTime);
        json.Key("distance");
        json.Double(stopDistance);
        json.EndObject();
    }
    if (skidpad) {
        json.Key("skidpad");
        json.StartObject();
        json.Key("radius");
        json.Double(radius);
        json.Key("speed");
        json.Double(heldSpeed);
        json.Key("lateral");
        json.Double(held);
        json.EndObject();
    }
    json.Key("samples");
    json.StartArray();
    for (auto& row : samples) {
        json.StartArray();
        for (double value : row) json.Double(value);
        json.EndArray();
    }
    json.EndArray();
    json.EndObject();
    answer << out.GetString() << std::endl;
    return 0;
}
