package com.example.clinic;

import jakarta.validation.Valid;
import java.util.List;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Controller;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.ui.Model;
import org.springframework.validation.BindingResult;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.ModelAttribute;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseBody;
import org.springframework.web.server.ResponseStatusException;

@Controller
public class OwnerController {
    private final OwnerRepository owners;

    OwnerController(OwnerRepository owners) {
        this.owners = owners;
    }

    @GetMapping("/")
    String welcome() {
        return "welcome";
    }

    @GetMapping("/owners")
    String list(@RequestParam(defaultValue = "") String lastName, @RequestParam(defaultValue = "1") int page,
            Model model) {
        Page<Owner> found = owners.findByLastNameStartingWith(lastName,
                PageRequest.of(page - 1, 3, Sort.by("lastName", "firstName")));
        model.addAttribute("page", found);
        return "owners";
    }

    @GetMapping("/owners/new")
    String form(Model model) {
        model.addAttribute("owner", new Owner());
        return "form";
    }

    @PostMapping("/owners/new")
    String create(@Valid @ModelAttribute("owner") Owner owner, BindingResult result) {
        return result.hasErrors() ? "form" : "redirect:/owners/" + owners.save(owner).getId();
    }

    @GetMapping("/owners/{id}")
    String show(@PathVariable int id, Model model) {
        model.addAttribute("owner", find(id));
        return "owner";
    }

    @PostMapping("/owners/{id}/pets/{pet}/visits")
    @Transactional
    public String visit(@PathVariable int id, @PathVariable int pet, @Valid Visit visit, BindingResult result) {
        if (result.hasErrors()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
        find(id).getPets().stream().filter(p -> p.getId() == pet).findFirst()
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND))
                .getVisits().add(visit);
        return "redirect:/owners/" + id;
    }

    @GetMapping("/api/owners/{id}")
    @ResponseBody
    Owner json(@PathVariable int id) {
        return find(id);
    }

    @GetMapping("/api/cities")
    @ResponseBody
    List<String> cities(@RequestParam String type) {
        return owners.citiesWith(type);
    }

    private Owner find(int id) {
        return owners.findById(id).orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND));
    }
}
