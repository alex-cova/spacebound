package com.example.aot;

import com.fasterxml.jackson.annotation.JsonSubTypes;
import com.fasterxml.jackson.annotation.JsonTypeInfo;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.util.Arrays;
import java.util.List;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * What the program reflects on by itself, which Spring's processing knows nothing of: classes that a mapper of its own
 * reads and writes, and annotations that it asks for. No signature of a handler names them.
 */
@RestController
public class MappedController {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Label {
        String value();
    }

    @Label("plain")
    public static class Plain {
        private String name;
        private int count;

        public String getName() {
            return name;
        }

        public void setName(String name) {
            this.name = name;
        }

        public int getCount() {
            return count;
        }

        public void setCount(int count) {
            this.count = count;
        }
    }

    public record Point(int x, int y) {}

    @JsonTypeInfo(use = JsonTypeInfo.Id.NAME, property = "type")
    @JsonSubTypes({
        @JsonSubTypes.Type(value = Dog.class, name = "dog"),
        @JsonSubTypes.Type(value = Cat.class, name = "cat")
    })
    public abstract static class Pet {
        public String name;
    }

    public static class Dog extends Pet {
        public int bones;
    }

    public static class Cat extends Pet {
        public int lives;
    }

    @GetMapping("/mapped")
    public String mapped() throws IOException {
        var mapper = new ObjectMapper();
        var plain = mapper.readValue("{\"name\":\"tea\",\"count\":2}", Plain.class);
        var point = mapper.readValue("{\"x\":3,\"y\":4}", Point.class);
        var points = mapper.readValue("[{\"x\":5,\"y\":6}]", new TypeReference<List<Point>>() {});
        var pets = mapper.readValue(
                "[{\"type\":\"dog\",\"name\":\"Rex\",\"bones\":2},{\"type\":\"cat\",\"name\":\"Tom\",\"lives\":9}]",
                mapper.getTypeFactory().constructCollectionType(List.class, Pet.class));
        return mapper.writeValueAsString(plain) + mapper.writeValueAsString(point) + points
                + mapper.writerFor(new TypeReference<List<Pet>>() {}).writeValueAsString(pets);
    }

    private static Object made() {
        return new Plain();
    }

    @GetMapping("/annotations")
    public String annotations() {
        var spring = RestController.class.getAnnotations();
        return made().getClass().getAnnotation(Label.class).value()
                + " " + getClass().isAnnotationPresent(RestController.class)
                + " " + Arrays.stream(spring).map(a -> a.annotationType().getSimpleName()).sorted().toList()
                + " " + ObjectMapper.class.getAnnotations().length
                + " " + Shape.class.getAnnotation(JsonSubTypes.class).value().length;
    }
}
