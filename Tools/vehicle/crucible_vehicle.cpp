// The bridge between Crucible and Project Chrono's vehicles: one request in JSON on standard input, one answer in JSON on standard
// output. A test drives a vehicle on flat rigid ground and says what it measured: acceleration at full throttle from rest;
// braking as a magazine does it, full throttle to `from` and then the brake held down to a stop.
//
// Request: {"model": "bmw_e90" | "sedan", "test": "acceleration" | "braking", "speeds": [m/s, ...], "friction": μ,
//           "step": s, "duration": s, "from": m/s (braking)}
// Answer:  {"ok": true, "model", "mass": kg, "reached": [{"speed", "time", "distance"}], "stop": {"time", "distance"},
//           "top": m/s, "samples": [[t, v, x, gear], ...] every 0.05 s} or {"ok": false, "error": "..."}; a stop's time and
//           distance count from the moment the brake went on.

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
#include "chrono_vehicle/ChVehicleDataPath.h"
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
    SetChronoDataPath(CHRONO_DATA_DIR);
    SetVehicleDataPath(std::string(CHRONO_DATA_DIR) + "vehicle/");
    std::string text((std::istreambuf_iterator<char>(std::cin)), std::istreambuf_iterator<char>());
    rapidjson::Document request;
    if (request.Parse(text.c_str()).HasParseError() || !request.IsObject()) {
        std::cout << Failure("the request is not a JSON object") << std::endl;
        return 1;
    }
    auto number = [&](const char* key, double fallback) { return request.HasMember(key) && request[key].IsNumber() ? request[key].GetDouble() : fallback; };
    std::string name = request.HasMember("model") && request["model"].IsString() ? request["model"].GetString() : "";
    std::string test = request.HasMember("test") && request["test"].IsString() ? request["test"].GetString() : "acceleration";
    if (test != "acceleration" && test != "braking") {
        std::cout << Failure("test is acceleration or braking") << std::endl;
        return 1;
    }
    double step = number("step", 1e-3), duration = number("duration", 30), friction = number("friction", 0.9);
    if (test == "braking" && !(request.HasMember("from") && request["from"].IsNumber())) {
        std::cout << Failure("braking needs from, the speed it starts at") << std::endl;
        return 1;
    }
    double from = test == "braking" ? request["from"].GetDouble() : 0;
    std::vector<double> speeds;
    if (request.HasMember("speeds") && request["speeds"].IsArray())
        for (auto& value : request["speeds"].GetArray())
            if (value.IsNumber()) speeds.push_back(value.GetDouble());

    // A straight 2 km road; the car starts 5 m from its west end, its wheels on the ground.
    const double length = 2000;
    auto model = Make(name, ChCoordsys<>(ChVector3d(-length / 2 + 5, 0, 0.5), QUNIT), step);
    if (!model) {
        std::cout << Failure("model " + name + " is none of bmw_e90, sedan") << std::endl;
        return 1;
    }
    auto& vehicle = model->Vehicle();
    RigidTerrain terrain(vehicle.GetSystem());
    auto ground = chrono_types::make_shared<ChContactMaterialSMC>();
    ground->SetFriction(static_cast<float>(friction));
    ground->SetRestitution(0.01f);
    ground->SetYoungModulus(2e7f);
    ground->SetPoissonRatio(0.3f);
    terrain.AddPatch(ground, ChCoordsys<>(), length, 20);
    terrain.Initialize();

    // The driver keeps to the line and asks for more speed than the car has: full throttle, no brake.
    auto path = StraightLinePath(ChVector3d(-length / 2, 0, 0.5), ChVector3d(length / 2, 0, 0.5), 1);
    ChPathFollowerDriver driver(vehicle, path, "road", 1000.0);
    driver.GetSteeringController().SetLookAheadDistance(5.0);
    driver.GetSteeringController().SetGains(0.5, 0, 0);
    driver.GetSpeedController().SetGains(0.4, 0, 0);
    driver.Initialize();

    const double start = vehicle.GetPos().x();
    std::vector<std::vector<double>> reached;  // speed, time, distance
    std::vector<std::vector<double>> samples;
    double top = 0, next = 0, stopTime = -1, stopDistance = -1, brakeTime = -1, brakeAt = 0;
    size_t pending = 0;
    while (true) {
        double time = vehicle.GetSystem()->GetChTime();
        double speed = vehicle.GetSpeed(), distance = vehicle.GetPos().x() - start;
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
        if (time >= duration || (test == "acceleration" && !speeds.empty() && pending == speeds.size())) break;
        DriverInputs inputs = driver.GetInputs();
        if (brakeTime >= 0) {
            inputs.m_throttle = 0;
            inputs.m_braking = 1;
        }
        driver.Synchronize(time);
        terrain.Synchronize(time);
        model->Synchronize(time, inputs, terrain);
        driver.Advance(step);
        terrain.Advance(step);
        model->Advance(step);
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
    json.Key("samples");
    json.StartArray();
    for (auto& row : samples) {
        json.StartArray();
        for (double value : row) json.Double(value);
        json.EndArray();
    }
    json.EndArray();
    json.EndObject();
    std::cout << out.GetString() << std::endl;
    return 0;
}
