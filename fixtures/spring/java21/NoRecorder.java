import jdk.jfr.FlightRecorder;
import jdk.jfr.Recording;

/** A native program answers as a JVM without the flight recorder. */
public class NoRecorder {
    public static void main(String[] args) throws Exception {
        System.out.println(FlightRecorder.isAvailable());
        try {
            FlightRecorder.getFlightRecorder();
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage());
        }
        try (var recording = new Recording()) {
            recording.start();
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage());
        }
    }
}
