// What the management interfaces ask of the collector: the number of
// collections and the search for locks in the heap.

long long spacebound_management_collections(void *self) {
    (void)self;
    return (long long)__atomic_load_n(&sb_gc_cycles, __ATOMIC_RELAXED);
}

// Fills `found` with the objects of a class, or of one that extends it, whose
// field at `offset` holds something, and tells how many there are. The world
// is stopped. Cells that a thread has not handed out yet are zero.
static size_t find_owned(spacebound_class_t *type, int64_t offset, void **found, size_t room) {
    size_t count = 0;
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->kind != SB_GC_OBJECT && c->kind != SB_GC_NATIVE) {
            continue;
        }
        for (size_t w = 0; w < (c->ncells + 63) / 64; w++) {
            for (uint64_t used = __atomic_load_n(&c->used[w], __ATOMIC_RELAXED); used; used &= used - 1) {
                char *obj = sb_gc_data(c) + (w * 64 + (size_t)__builtin_ctzll(used)) * c->cell;
                spacebound_class_t *each = *(spacebound_class_t **)obj;
                while (each && each != type) {
                    each = each->super;
                }
                if (!each || !*(void **)(obj + offset)) {
                    continue;
                }
                if (count < room) {
                    found[count] = obj;
                }
                count++;
            }
        }
    }
    return count;
}

void *spacebound_management_owned(void *type, int64_t offset) {
    size_t room = 64;
    while (1) {
        void *array = spacebound_new_objarray(&spacebound_Object_class, (int)room);
        if (!array || !sb_gc_pause_world()) {
            return array;
        }
        // The array keeps them alive once the other threads go on.
        size_t count = find_owned(type, offset, (void **)ARRAY_DATA(array), room);
        sb_gc_resume_world();
        if (count <= room) {
            void *exact = spacebound_new_objarray(&spacebound_Object_class, (int)count);
            if (exact) {
                memcpy(ARRAY_DATA(exact), ARRAY_DATA(array), count * sizeof(void *));
            }
            return exact;
        }
        room = count * 2;
    }
}
